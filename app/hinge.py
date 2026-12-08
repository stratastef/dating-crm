"""Hinge connector: reads the account owner's own matches and messages. It cannot send, like or pass.

Hinge has no web client. Its phone app talks to `prod-api.hingeaws.net`, and its chat runs on Sendbird: each
match is a Sendbird group channel. The stored "token" is a small JSON object made by `scripts/hinge-login`
(see `parse_credentials()`), because Hinge wants its install ID beside the bearer token.

The API is unofficial. The shapes here follow public reverse-engineering write-ups and are not confirmed against
a real account: see docs/modules/hinge-connector.md for the list of assumptions.
"""

import json
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import UTC, datetime

import httpx
from websockets.sync.client import connect

from app.connectors import Connector

HINGE_API = "https://prod-api.hingeaws.net"
SENDBIRD_APP_ID = "3CDAD91C-1E0D-4A0D-BBEE-9671988BF9E9"
SENDBIRD_API = f"https://api-{SENDBIRD_APP_ID.lower()}.sendbird.com"
SENDBIRD_WS = f"wss://ws-{SENDBIRD_APP_ID.lower()}.sendbird.com"

# The iOS app these requests say they come from. Hinge may refuse a version it no longer supports: raise these
# to a current release (App Store > Hinge > Version History) when it does.
APP_VERSION = "9.82.0"
BUILD_NUMBER = "11616"
OS_VERSION = "26.0"

CHANNEL_PAGE = 100
MESSAGE_PAGE = 200


@dataclass(frozen=True)
class Credentials:
    token: str  # Hinge bearer token
    identity_id: str  # the account owner's Hinge user ID, also their Sendbird user ID
    install_id: str
    device_id: str = ""
    session_id: str = ""


def parse_credentials(token: str) -> Credentials:
    """The JSON object `scripts/hinge-login` prints: `token`, `identity_id`, `install_id`, and optionally
    `device_id` and `session_id`. Raises ValueError, naming no value, when it is not that."""
    try:
        data = json.loads(token)
    except json.JSONDecodeError:
        raise ValueError("the Hinge token is the JSON object scripts/hinge-login prints") from None
    if not isinstance(data, dict):
        raise ValueError("the Hinge token is the JSON object scripts/hinge-login prints")
    missing = [key for key in ("token", "identity_id", "install_id") if not isinstance(data.get(key), str) or not data[key]]
    if missing:
        raise ValueError(f"the Hinge token is missing {', '.join(missing)}")
    return Credentials(
        token=data["token"],
        identity_id=data["identity_id"],
        install_id=data["install_id"],
        device_id=str(data.get("device_id") or ""),
        session_id=str(data.get("session_id") or ""),
    )


def hinge_headers(credentials: Credentials | None = None) -> dict[str, str]:
    """The headers Hinge's iOS app sends. Without credentials, the ones a sign-in request carries."""
    headers = {
        "X-App-Version": APP_VERSION,
        "X-Build-Number": BUILD_NUMBER,
        "X-OS-Version": OS_VERSION,
        "X-Device-Platform": "iOS",
        "User-Agent": f"Hinge/{BUILD_NUMBER} CFNetwork/3857.100.1 Darwin/25.0.0",
        "Accept": "*/*",
    }
    if credentials:
        headers |= {
            "Authorization": f"Bearer {credentials.token}",
            "X-Install-Id": credentials.install_id,
            "X-Device-Id": credentials.device_id,
            "X-Session-Id": credentials.session_id,
        }
    return headers


class SendbirdLoginFailed(Exception):
    """Sendbird's websocket did not answer with a session key."""


def _first_frame(url: str, jwt: str) -> str:
    """Open Sendbird's websocket with the JWT Hinge issued and return the first frame it sends."""
    with connect(url, additional_headers={"SENDBIRD-WS-TOKEN": jwt}, open_timeout=30, close_timeout=5) as socket:
        frame = socket.recv(timeout=30)
    return frame if isinstance(frame, str) else frame.decode()


class HingeConnector(Connector):
    app = "hinge"
    # Read-only by design: there is no send, like or pass here, so nothing can reach a match by mistake.
    capabilities = frozenset({"read_matches", "read_messages"})

    transport: httpx.BaseTransport | None = None  # tests put a stub here; None is the real network
    first_frame = staticmethod(_first_frame)  # tests replace it; the real one opens Sendbird's websocket

    def __init__(self) -> None:
        self._session_key: str | None = None  # Sendbird's, kept for the rest of this sync

    @staticmethod
    def token_problem(token: str) -> str | None:
        try:
            parse_credentials(token)
        except ValueError as error:
            return str(error)
        return None

    def read_matches(self, token: str) -> list[dict]:
        """Every match: `id` (the Sendbird channel URL), `name`, `has_messages`, and `last_message_id`."""
        credentials = parse_credentials(token)
        matches = []
        with self._sendbird(credentials) as client:
            for channel in self._channels(client, credentials.identity_id):
                if channel.get("freeze"):  # assumed: Hinge freezes the channel of an unmatched person
                    continue
                them = [member for member in channel.get("members", []) if member["user_id"] != credentials.identity_id]
                if not them:
                    continue
                last = channel.get("last_message")
                matches.append(
                    {
                        "id": channel["channel_url"],
                        "name": them[0].get("nickname") or "Hinge match",
                        "has_messages": bool(last),
                        "last_message_id": str(last["message_id"]) if last else None,
                    }
                )
        return matches

    def read_messages(self, token: str, match_id: str) -> list[dict]:
        """Every text message of a match, oldest first: `id`, `sender` (`me` or `them`), `body`, `sent_at`."""
        credentials = parse_credentials(token)
        seen: dict[int, dict] = {}
        with self._sendbird(credentials) as client:
            since = 0
            while True:
                response = client.get(
                    f"/v3/group_channels/{match_id}/messages",
                    params={"message_ts": since, "prev_limit": 0, "next_limit": MESSAGE_PAGE, "include": "true"},
                )
                response.raise_for_status()
                page = response.json()["messages"]
                new = [message for message in page if message["message_id"] not in seen]
                seen.update((message["message_id"], message) for message in new)
                # `include` repeats the message at `since`, so a full page of nothing new means we are stuck.
                if len(page) < MESSAGE_PAGE or not new:
                    break
                since = page[-1]["created_at"]
        return [
            {
                "id": str(message["message_id"]),
                "sender": "me" if message["user"]["user_id"] == credentials.identity_id else "them",
                "body": message["message"],
                "sent_at": datetime.fromtimestamp(message["created_at"] / 1000, UTC).isoformat(),
            }
            for message in sorted(seen.values(), key=lambda message: message["created_at"])
            # Photos, voice notes and Hinge's own notices are other types: only text becomes a chat line.
            if message.get("type") == "MESG"
        ]

    def _sendbird(self, credentials: Credentials) -> httpx.Client:
        key = self._session_key
        if key is None:
            with httpx.Client(
                base_url=HINGE_API, headers=hinge_headers(credentials), transport=self.transport, timeout=30
            ) as hinge:
                response = hinge.post("/message/authenticate", json={"refresh": False})
                # The error names the status and URL only. The token is in a header and is never part of it.
                response.raise_for_status()
                jwt = response.json()["token"]
            frame = self.first_frame(f"{SENDBIRD_WS}/?user_id={credentials.identity_id}&ai={SENDBIRD_APP_ID}", jwt)
            if not frame.startswith("LOGI"):
                raise SendbirdLoginFailed(frame[:4])
            login = json.loads(frame[4:])
            if not login.get("key"):
                raise SendbirdLoginFailed(str(login.get("code", "no key")))
            key = self._session_key = str(login["key"])
        return httpx.Client(
            base_url=SENDBIRD_API,
            headers={"Session-Key": key, "Accept": "application/json"},
            transport=self.transport,
            timeout=30,
        )

    @staticmethod
    def _channels(client: httpx.Client, identity_id: str) -> Iterator[dict]:
        next_token = ""
        while True:
            response = client.get(
                f"/v3/users/{identity_id}/my_group_channels",
                params={
                    "token": next_token,
                    "limit": CHANNEL_PAGE,
                    "show_member": "true",
                    "show_empty": "true",  # a match nobody has written to yet
                    "member_state_filter": "joined_only",
                    "order": "latest_last_message",
                },
            )
            response.raise_for_status()
            data = response.json()
            yield from data["channels"]
            next_token = data.get("next")
            if not next_token:
                return
