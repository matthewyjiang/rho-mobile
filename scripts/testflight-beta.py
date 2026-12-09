#!/usr/bin/env -S uv run --locked --script
# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]>=2.8"]
# ///
"""Hands a build the TestFlight workflow uploaded to its testers.

Waits for App Store Connect to process the build, sets its What to Test,
and, when TESTFLIGHT_GROUP names one of the app's external beta groups,
adds the build to it and submits it for beta review.

    scripts/testflight-beta.py   # needs uv

Reads from the environment: ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the
App Store Connect API key), BUNDLE_ID, MARKETING_VERSION, BUILD_NUMBER,
WHAT_TO_TEST, and TESTFLIGHT_GROUP, which may be empty.
"""

import email.utils
import http.client
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com/v1"
# Processing usually takes 5 to 15 minutes.
POLL_SECONDS = 30
PROCESSING_TIMEOUT_SECONDS = 45 * 60
# A GET that fails on App Store Connect's side, or on the way there, is
# tried again this many times, a poll apart.
GET_RETRIES = 5
# App Store Connect now and then refuses a valid token (401) for one
# request; any request, a GET or not, is tried again once with a new
# token, which a refusal leaves safe to do.
UNAUTHORIZED_RETRIES = 1
UNAUTHORIZED_PAUSE_SECONDS = 5
# Back-dated, so a runner clock a little ahead of Apple's never gives a
# token issued in the future; its whole lifetime stays inside the 20
# minutes Apple allows.
TOKEN_BACKDATE_SECONDS = 60
TOKEN_LIFETIME_SECONDS = 660
WHATS_NEW_MAX = 4000


class ApiError(Exception):
    pass


def token() -> str:
    # One per request: a token lives 20 minutes at most, and the wait for
    # processing outlasts one.
    issued = int(time.time()) - TOKEN_BACKDATE_SECONDS
    claims = {
        "iss": os.environ["ASC_ISSUER_ID"],
        "iat": issued,
        "exp": issued + TOKEN_LIFETIME_SECONDS,
        "aud": "appstoreconnect-v1",
    }
    with open(os.environ["ASC_KEY_PATH"]) as key:
        return jwt.encode(
            claims,
            key.read(),
            algorithm="ES256",
            headers={"kid": os.environ["ASC_KEY_ID"]},
        )


def clock_skew(response_date: str | None) -> str:
    """How far this runner's clock is from App Store Connect's, by the
    refusal's Date header, for telling a clock problem from a key one."""
    try:
        apple = email.utils.parsedate_to_datetime(response_date).timestamp()
    except (TypeError, ValueError):
        return f"Date header {response_date!r} unreadable"
    return f"runner clock {time.time() - apple:+.0f} s from App Store Connect's"


def call(method: str, path: str, body: dict | None = None, query: dict[str, str] | None = None) -> dict:
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    attempts = GET_RETRIES + 1 if method == "GET" else 1
    attempt, refusals = 1, 0
    while True:
        request = urllib.request.Request(
            url,
            method=method,
            data=json.dumps(body).encode() if body else None,
            headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                data = response.read()
            return json.loads(data) if data else {}
        # HTTPError first: it is an OSError too.
        except urllib.error.HTTPError as error:
            detail = error.read().decode(errors="replace")
            failure = ApiError(f"{method} {path}: HTTP {error.code}: {detail}")
            if error.code == 401:
                failure = ApiError(f"{failure} ({clock_skew(error.headers.get('Date'))})")
                refusals += 1
                if refusals > UNAUTHORIZED_RETRIES:
                    raise failure from None
                print(f"{failure}; trying again with a new token", flush=True)
                time.sleep(UNAUTHORIZED_PAUSE_SECONDS)
                continue
            if error.code != 429 and error.code < 500:
                raise failure from None
        except (OSError, http.client.HTTPException) as error:
            failure = ApiError(f"{method} {path}: {error}")
        if attempt == attempts:
            raise failure
        attempt += 1
        print(f"{failure}; trying again", flush=True)
        time.sleep(POLL_SECONDS)


def processed_build(app: str, version: str, number: str) -> str:
    query = {
        "filter[app]": app,
        "filter[preReleaseVersion.version]": version,
        "filter[version]": number,
        "fields[builds]": "processingState",
    }
    deadline = time.monotonic() + PROCESSING_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        builds = call("GET", "/builds", query=query)["data"]
        state = builds[0]["attributes"]["processingState"] if builds else "not listed yet"
        if state == "VALID":
            return builds[0]["id"]
        if state in ("FAILED", "INVALID"):
            sys.exit(f"App Store Connect could not process build {version} ({number}): {state}")
        print(f"build {version} ({number}): {state}", flush=True)
        time.sleep(POLL_SECONDS)
    sys.exit(f"build {version} ({number}) was not processed within {PROCESSING_TIMEOUT_SECONDS // 60} minutes")


def set_what_to_test(build: str, locale: str, text: str) -> None:
    localizations = call("GET", f"/builds/{build}/betaBuildLocalizations")["data"]
    existing = next((loc for loc in localizations if loc["attributes"]["locale"] == locale), None)
    if existing:
        call(
            "PATCH",
            f"/betaBuildLocalizations/{existing['id']}",
            {"data": {"type": "betaBuildLocalizations", "id": existing["id"], "attributes": {"whatsNew": text}}},
        )
    else:
        call(
            "POST",
            "/betaBuildLocalizations",
            {
                "data": {
                    "type": "betaBuildLocalizations",
                    "attributes": {"locale": locale, "whatsNew": text},
                    "relationships": {"build": {"data": {"type": "builds", "id": build}}},
                }
            },
        )


def send_to_group(app: str, build: str, name: str) -> None:
    groups = call("GET", "/betaGroups", query={"filter[app]": app, "filter[name]": name})["data"]
    group = next((g for g in groups if g["attributes"]["name"] == name), None)
    if group is None:
        sys.exit(f"the app has no TestFlight group named {name!r} (TESTFLIGHT_GROUP)")
    if group["attributes"]["isInternalGroup"]:
        # Automatic distribution hands an internal group every build.
        sys.exit(f"{name!r} is an internal group: turn on its automatic distribution instead")
    call("POST", f"/betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build}]})
    # External testers get a build once it passes beta review; after a
    # version's first build, that is usually at once. A rerun finds it
    # already submitted.
    submitted = call("GET", "/betaAppReviewSubmissions", query={"filter[build]": build})["data"]
    if submitted:
        print(f"added to {name!r}, already submitted for beta review")
        return
    call(
        "POST",
        "/betaAppReviewSubmissions",
        {
            "data": {
                "type": "betaAppReviewSubmissions",
                "relationships": {"build": {"data": {"type": "builds", "id": build}}},
            }
        },
    )
    print(f"added to {name!r} and submitted for beta review")


def main() -> None:
    env = os.environ
    version, number = env["MARKETING_VERSION"], env["BUILD_NUMBER"]
    apps = call("GET", "/apps", query={"filter[bundleId]": env["BUNDLE_ID"]})["data"]
    if not apps:
        sys.exit(f"App Store Connect has no app with the bundle ID {env['BUNDLE_ID']}")
    app = apps[0]
    build = processed_build(app["id"], version, number)
    set_what_to_test(build, app["attributes"]["primaryLocale"], env["WHAT_TO_TEST"][:WHATS_NEW_MAX])
    print(f"build {version} ({number}): What to Test set")
    if env.get("TESTFLIGHT_GROUP"):
        send_to_group(app["id"], build, env["TESTFLIGHT_GROUP"])


if __name__ == "__main__":
    try:
        main()
    except ApiError as error:
        sys.exit(str(error))
