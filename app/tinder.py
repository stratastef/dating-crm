"""Tinder connector: reads the account owner's own matches, messages and candidates, sends messages, likes and
passes, and spends a Super Like or Boost the account holds, with their web session token.

The API is unofficial. The request and response shapes here follow public write-ups of the web client and are
not confirmed against a real account: see docs/modules/tinder-connector.md for the list of assumptions.
"""

import logging
import random
import time
from collections.abc import Iterator
from datetime import date

import httpx

from app.connectors import Connector, unpack_session

PAGE_SIZE = 60

log = logging.getLogger("tinder")

# Seconds between two requests to Tinder, plus up to as much again at random. A first sync reads every chat;
# on 2026-12-08 a burst of ~25 chat reads in a row ended with a 401 on one chat.
PACE_SECONDS = 1.0


class OneChatRefused(Exception):
    """Tinder refused one chat's messages while the session still reads the profile: not an auth failure, so the
    connector stays on and the sync goes on with the other chats."""


class TinderConnector(Connector):
    app = "tinder"
    capabilities = frozenset(
        {"read_matches", "read_messages", "send", "read_candidates", "like", "pass", "super_like", "boost"}
    )

    transport: httpx.BaseTransport | None = None  # tests put a stub here; None is the real network

    def __init__(self) -> None:
        self._person_of: dict[str, str] = {}  # match id -> the other person's user id

    def read_matches(self, token: str) -> list[dict]:
        """Every match: `id`, `name`, `has_messages`, `last_message_id` (None if unknown or no messages), `photos`
        (URLs, in the app's order) and `profile` (the `MatchProfile` fields Tinder gives)."""
        matches = []
        with self._client(token) as client:
            # The web client lists matches without and with messages separately.
            for has_messages in (False, True):
                for match in self._pages(client, "/v2/matches", "matches", {"message": int(has_messages)}):
                    self._person_of[match["_id"]] = match["person"]["_id"]
                    matches.append(parse_match(match, has_messages))
        return matches

    def read_messages(self, token: str, match_id: str) -> list[dict]:
        """Every message of a match: `id`, `sender` (`me` or `them`), `body`, `sent_at` (ISO 8601)."""
        if match_id not in self._person_of:
            self.read_matches(token)
        them = self._person_of[match_id]
        with self._client(token) as client:
            try:
                messages = list(self._pages(client, f"/v2/matches/{match_id}/messages", "messages", {}))
            except httpx.HTTPStatusError as error:
                # A 401 on one chat is only an ended session if the profile is refused as well.
                if error.response.status_code != 401 or client.get("/v2/profile?include=user").status_code != 200:
                    raise
                log.warning("Tinder refused one chat (%s) but the session still reads the profile", match_id)
                raise OneChatRefused(f"Tinder refused the messages of match {match_id}") from error
        return [parse_message(message, them) for message in messages]

    def send(self, token: str, match_id: str, text: str) -> dict:
        """Send one message to a match. Returns the sent message's `id` and `sent_at` (ISO 8601)."""
        with self._client(token) as client:
            response = client.post(f"/user/matches/{match_id}", json={"message": text})
            response.raise_for_status()
            message = response.json()
        return {"id": message["_id"], "sent_at": message["sent_date"]}

    def read_candidates(self, token: str) -> list[dict]:
        """The next profiles Tinder offers to swipe on: `id`, `name`, `bio` (may be empty), `photos` (URLs), `age`
        and `distance_mi` (None when Tinder leaves them out), and `profile` (the `MatchProfile` fields Tinder gives)."""
        with self._client(token) as client:
            response = client.get("/v2/recs/core")
            response.raise_for_status()
            return [
                {
                    "id": result["user"]["_id"],
                    "name": result["user"]["name"],
                    "bio": result["user"].get("bio", ""),
                    "photos": [photo["url"] for photo in result["user"].get("photos", [])],
                    "age": _age(result["user"].get("birth_date")),
                    "distance_mi": result.get("distance_mi"),
                    "profile": {**_profile(result["user"]), "distance_mi": result.get("distance_mi")},
                }
                # Tinder answers without `results` when it has nobody left to show.
                for result in response.json()["data"].get("results") or []
            ]

    def like(self, token: str, profile_id: str) -> None:
        """A free like. Paid items (Super Like, Boost) have their own endpoints and methods, below."""
        self._swipe(token, "like", profile_id)

    def super_like(self, token: str, profile_id: str) -> bool:
        """Spend one Super Like the account holds on a profile. False when it holds none; nothing is bought."""
        return self._spend(token, f"/like/{profile_id}/super")

    def boost(self, token: str) -> bool:
        """Start one Boost the account holds. False when it holds none; nothing is bought."""
        return self._spend(token, "/boost")

    def _spend(self, token: str, path: str) -> bool:
        with self._client(token) as client:
            response = client.post(path)
            response.raise_for_status()
            return not response.json().get("limit_exceeded")

    def pass_(self, token: str, profile_id: str) -> None:
        self._swipe(token, "pass", profile_id)

    def _swipe(self, token: str, direction: str, profile_id: str) -> None:
        with self._client(token) as client:
            client.get(f"/{direction}/{profile_id}").raise_for_status()

    def _client(self, token: str) -> httpx.Client:
        # In-app sign-in also stores tinder.com's own device and version headers with the token.
        token, extra = unpack_session(token)
        return httpx.Client(
            base_url="https://api.gotinder.com",
            headers={**extra, "X-Auth-Token": token},
            transport=self.transport,
            timeout=30,
            # Paced on the real network only: tests stub the transport and run at full speed.
            event_hooks={"request": [_pace]} if self.transport is None else {},
        )

    @staticmethod
    def _pages(client: httpx.Client, path: str, key: str, params: dict) -> Iterator[dict]:
        page_token = None
        while True:
            page = {"page_token": page_token} if page_token else {}
            response = client.get(path, params={"count": PAGE_SIZE, **params, **page})
            # The error names the status and URL only. The token is in a header and is never part of it.
            response.raise_for_status()
            data = response.json()["data"]
            yield from data[key]
            page_token = data.get("next_page_token")
            if not page_token:
                return


_last_request = 0.0


def _pace(request: httpx.Request) -> None:
    """Wait so that requests to Tinder are at least `PACE_SECONDS` apart, with jitter, like a person's client."""
    global _last_request
    wait = _last_request + PACE_SECONDS * (1 + random.random()) - time.monotonic()
    if wait > 0:
        time.sleep(wait)
    _last_request = time.monotonic()


def parse_match(match: dict, has_messages: bool) -> dict:
    """One match as Tinder's `/v2/matches` lists it, in the connector's shape (see `read_matches`). Also used for
    matches the phone reads through tinder.com and uploads (`app.phone_sync`)."""
    preview = match.get("messages") or []
    # Newest by date, so the order of the preview list does not matter.
    newest = max(preview, key=lambda message: message["sent_date"], default=None)
    person = match["person"]
    return {
        "id": match["_id"],
        "name": person["name"],
        "has_messages": has_messages,
        "last_message_id": newest["_id"] if has_messages and newest else None,
        "photos": [photo["url"] for photo in person.get("photos", []) if photo.get("url")],
        "profile": _profile(person),
    }


def parse_message(message: dict, them: str) -> dict:
    """One message as Tinder lists it, in the connector's shape (see `read_messages`). `them` is the other
    person's user id."""
    return {
        "id": message["_id"],
        "sender": "them" if message["from"] == them else "me",
        "body": message["message"],
        "sent_at": message["sent_date"],
    }


def _age(birth_date: str | None) -> int | None:
    """Whole years since an ISO 8601 birth date."""
    if not birth_date:
        return None
    born, today = date.fromisoformat(birth_date[:10]), date.today()
    return today.year - born.year - ((today.month, today.day) < (born.month, born.day))


def _profile(person: dict) -> dict:
    """The `MatchProfile` fields of a Tinder match's `person`. Tinder has no prompts; a missing field stays out."""
    jobs = person.get("jobs") or []
    schools = person.get("schools") or []
    title = (jobs[0].get("title") or {}).get("name") if jobs else None
    company = (jobs[0].get("company") or {}).get("name") if jobs else None
    return {
        "bio": person.get("bio") or "",
        "age": _age(person.get("birth_date")),
        "job": " at ".join(filter(None, [title, company])) or None,
        "school": schools[0].get("name") if schools else None,
        "city": (person.get("city") or {}).get("name"),
    }
