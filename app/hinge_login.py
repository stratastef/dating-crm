"""Sign in to Hinge by text message and print the token to paste under Connected apps > Hinge:

    uv run python -m app.hinge_login +15555550123

Hinge has no website to copy a token from, so this signs in the way its iPhone app does: it texts you a code,
and may then email you a second one for a new device. It prints one line of JSON. That line is a password for
your Hinge account: paste it only into Connected apps. Nothing is stored or sent anywhere else.
"""

import json
import sys
import uuid
from collections.abc import Callable

import httpx

from app.hinge import HINGE_API, hinge_headers


class SignInFailed(Exception):
    pass


def sign_in(
    phone_number: str,
    ask: Callable[[str], str] = input,
    transport: httpx.BaseTransport | None = None,
) -> str:
    """Run Hinge's text-message sign-in and return the token as one line of JSON. `ask` reads each code."""
    install_id = str(uuid.uuid4())
    device_id = str(uuid.uuid4()).upper()
    session_id = str(uuid.uuid4()).upper()
    headers = hinge_headers() | {"X-Install-Id": install_id, "X-Device-Id": device_id, "X-Session-Id": session_id}
    with httpx.Client(base_url=HINGE_API, headers=headers, transport=transport, timeout=30) as client:
        _check(client.post("/identity/install", json={"installId": install_id}), "register this sign-in")
        _check(
            client.post("/auth/sms/v2/initiate", json={"deviceId": device_id, "phoneNumber": phone_number}),
            "text you a code",
        )
        code = ask(f"Code Hinge texted to {phone_number}: ").strip()
        response = client.post(
            "/auth/sms/v2",
            json={"installId": install_id, "deviceId": device_id, "phoneNumber": phone_number, "otp": code},
        )
        if response.status_code == 412 and response.json().get("caseId"):
            # Hinge asks a new device to confirm by email as well.
            case = response.json()
            email_code = ask(f"Code Hinge emailed to {case.get('email', 'your email')}: ").strip()
            response = client.post(
                "/auth/device/validate",
                json={"installId": install_id, "deviceId": device_id, "code": email_code, "caseId": case["caseId"]},
            )
        _check(response, "accept the code")
        signed_in = response.json()
    return json.dumps(
        {
            "token": signed_in["token"],
            "identity_id": signed_in["identityId"],
            "install_id": install_id,
            "device_id": device_id,
            "session_id": session_id,
            "expires": signed_in.get("expires"),
        }
    )


def _check(response: httpx.Response, step: str) -> None:
    if response.is_error:
        raise SignInFailed(f"Hinge did not {step}: HTTP {response.status_code}")


if __name__ == "__main__":
    if len(sys.argv) != 2 or not sys.argv[1].startswith("+"):
        sys.exit("usage: uv run python -m app.hinge_login +15555550123 (your Hinge phone number, with country code)")
    try:
        print(sign_in(sys.argv[1]))
    except SignInFailed as error:
        sys.exit(str(error))
