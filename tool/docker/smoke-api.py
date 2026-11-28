import base64
import http.client
import json
import os
import secrets
from http.cookiejar import CookieJar
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import HTTPCookieProcessor, Request, build_opener


origin = os.environ["HERMUSE_RELAY_ORIGIN"]
admin_token = os.environ["HERMUSE_RELAY_ADMIN_TOKEN"]
username = os.environ["HERMES_DASHBOARD_BASIC_AUTH_USERNAME"]
password = os.environ["HERMES_DASHBOARD_BASIC_AUTH_PASSWORD"]
base = "http://relay:8787"
jar = CookieJar()
opener = build_opener(HTTPCookieProcessor(jar))


def request(path, method="GET", body=None, request_origin=origin, headers=None):
    request_headers = dict(headers or {})
    if request_origin is not None:
        request_headers["Origin"] = request_origin
    data = None if body is None else json.dumps(body).encode()
    if data is not None:
        request_headers["Content-Type"] = "application/json"
    req = Request(base + path, data=data, headers=request_headers, method=method)
    try:
        with opener.open(req, timeout=8) as response:
            return response.status, response.read()
    except HTTPError as error:
        return error.code, error.read()


def require(condition, message):
    if not condition:
        raise AssertionError(message)


resolved_status, resolved_body = request(
    "/relay/resolve?url=" + quote("http://hermes:9119", safe=""),
    request_origin=None,
)
require(resolved_status == 200, f"upstream resolution returned {resolved_status}")
upstream_id = json.loads(resolved_body)["id"]
expected_upstream_id = os.environ.get("EXPECTED_UPSTREAM_ID")
require(
    expected_upstream_id is None or upstream_id == expected_upstream_id,
    f"upstream ID changed: expected {expected_upstream_id}, got {upstream_id}",
)
prefix = f"/hermes/{upstream_id}"
status, body = request("/", request_origin=None)
require(status == 200 and b"<html" in body.lower(), f"Web root returned {status}")
require(b"hermuse" in body.lower(), "Relay did not serve the Hermuse Web source build")

status, _ = request("/admin/upstreams", request_origin=None)
require(status == 401, f"Relay admin auth accepted missing token: {status}")
status, body = request(
    "/admin/upstreams",
    request_origin=None,
    headers={"Authorization": f"Bearer {admin_token}"},
)
require(status == 200, f"Relay admin auth rejected valid token: {status}")
require(json.loads(body)["upstreams"], "Relay upstream registry was empty")
status, _ = request(
    "/admin/upstreams",
    method="POST",
    body={"base_url": "http://unused.invalid:9119"},
    request_origin="https://wrong.example",
    headers={"Authorization": f"Bearer {admin_token}"},
)
require(status == 403, f"Relay admin Origin check returned {status}")

providers_status, providers_body = request(
    prefix + "/api/auth/providers", request_origin=None
)
require(providers_status == 200, f"Hermes auth provider list returned {providers_status}")
providers = json.loads(providers_body)["providers"]
password_providers = [provider["name"] for provider in providers if provider["supports_password"]]
require(password_providers, "Hermes has no configured password provider")
provider = password_providers[0]

status, _ = request(
    prefix + "/auth/password-login",
    method="POST",
    body={"provider": provider, "username": username, "password": password},
    request_origin="https://wrong.example",
)
require(status == 403, f"Relay proxy Origin check returned {status}")
status, _ = request(
    prefix + "/auth/password-login",
    method="POST",
    body={"provider": provider, "username": username, "password": "incorrect-smoke-password"},
)
require(status == 401, f"Hermes accepted invalid password or returned {status}")
status, body = request(
    prefix + "/auth/password-login",
    method="POST",
    body={"provider": provider, "username": username, "password": password},
)
require(status == 200 and json.loads(body).get("ok") is True, f"Hermes login failed: {status}")
status, _ = request(prefix + "/api/auth/me")
require(status == 200, f"Hermes session did not persist through Relay: {status}")

status, body = request(prefix + "/api/auth/ws-ticket", method="POST", body={})
require(status == 200, f"Hermes WS ticket request returned {status}")
ticket = json.loads(body)["ticket"]
cookie_header = "; ".join(f"{cookie.name}={cookie.value}" for cookie in jar)
path = f"/hermes/{upstream_id}/api/ws?ticket={quote(ticket, safe='')}"


def websocket_status(request_origin):
    connection = http.client.HTTPConnection("relay", 8787, timeout=8)
    connection.putrequest("GET", path)
    connection.putheader("Connection", "Upgrade")
    connection.putheader("Upgrade", "websocket")
    connection.putheader("Sec-WebSocket-Version", "13")
    connection.putheader("Sec-WebSocket-Key", base64.b64encode(secrets.token_bytes(16)).decode())
    connection.putheader("Origin", request_origin)
    connection.putheader("Cookie", cookie_header)
    connection.endheaders()
    try:
        response = connection.getresponse()
        return response.status
    finally:
        connection.close()


require(websocket_status("https://wrong.example") == 403, "Relay accepted a wrong WebSocket Origin")
require(websocket_status(origin) == 101, "authenticated WebSocket upgrade through Relay failed")
print(f"upstream_id={upstream_id}")
print("API smoke passed: Web, Relay auth/Origin, Hermes auth, and WebSocket 101")
