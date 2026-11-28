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
dashboard_origin = os.environ["HERMUSE_RELAY_DASHBOARD_ORIGIN"]
dashboard_base = "http://relay:8788"
jar = CookieJar()
opener = build_opener(HTTPCookieProcessor(jar))
dashboard_jar = CookieJar()
dashboard_opener = build_opener(HTTPCookieProcessor(dashboard_jar))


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


def dashboard_request(path, method="GET", body=None, request_origin=dashboard_origin):
    request_headers = {}
    if request_origin is not None:
        request_headers["Origin"] = request_origin
    data = None if body is None else json.dumps(body).encode()
    if data is not None:
        request_headers["Content-Type"] = "application/json"
    req = Request(
        dashboard_base + path,
        data=data,
        headers=request_headers,
        method=method,
    )
    try:
        with dashboard_opener.open(req, timeout=8) as response:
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

status, body = dashboard_request("/", request_origin=None)
require(status == 200 and b"<html" in body.lower(), f"Dashboard root returned {status}")
status, body = dashboard_request("/api/auth/providers", request_origin=None)
require(status == 200, f"Dashboard auth provider list returned {status}")
dashboard_providers = json.loads(body)["providers"]
dashboard_password_providers = [
    item["name"] for item in dashboard_providers if item["supports_password"]
]
require(dashboard_password_providers, "Dashboard has no password login provider")
dashboard_provider = dashboard_password_providers[0]
status, _ = dashboard_request(
    "/auth/password-login",
    method="POST",
    body={
        "provider": dashboard_provider,
        "username": username,
        "password": password,
    },
    request_origin="https://wrong.example",
)
require(status == 403, f"Dashboard Relay accepted wrong Origin: {status}")
status, body = dashboard_request(
    "/auth/password-login",
    method="POST",
    body={
        "provider": dashboard_provider,
        "username": username,
        "password": password,
    },
)
require(status == 200 and json.loads(body).get("ok") is True, "Dashboard login failed")
status, _ = dashboard_request("/api/auth/me")
require(status == 200, "Dashboard Hermes session did not persist through Relay")

status, body = dashboard_request("/api/model/options?include_unconfigured=1")
require(status == 200, f"include_unconfigured=1 returned {status}")
model_options = json.loads(body)["providers"]
unconfigured = [
    item
    for item in model_options
    if item.get("auth_type") == "api_key" and item.get("key_env") and not item.get("authenticated")
]
require(unconfigured, "include_unconfigured=1 returned no unconfigured API-key provider")
credential_key = unconfigured[0]["key_env"]
status, body = dashboard_request("/api/env")
require(status == 200, f"Dashboard provider env GET returned {status}")
fake_key = "hermuse-smoke-not-a-real-provider-key"
status, _ = dashboard_request(
    "/api/env", method="PUT", body={"key": credential_key, "value": fake_key}
)
require(status == 200, f"Dashboard provider env PUT returned {status}")
status, body = dashboard_request("/api/env")
require(status == 200, f"Dashboard provider env verification GET returned {status}")
env_rows = json.loads(body)
credential = env_rows[credential_key]
require(credential["is_set"], "Provider env value was not saved")
provider_slug = credential["provider"]
require(provider_slug, "Provider env metadata did not identify its provider")
status, body = dashboard_request("/api/model/options?include_unconfigured=1")
require(status == 200, f"authenticated provider options returned {status}")
authenticated_provider = next(
    (
        item
        for item in json.loads(body)["providers"]
        if item.get("slug") == provider_slug
    ),
    None,
)
require(
    authenticated_provider is not None
    and authenticated_provider.get("authenticated") is True,
    f"saved credential did not authenticate provider {provider_slug}",
)
require(
    "auth_type" not in authenticated_provider
    and "key_env" not in authenticated_provider,
    "authenticated model row unexpectedly included auth metadata",
)
status, _ = dashboard_request(
    "/api/env", method="DELETE", body={"key": credential_key}
)
require(status == 200, f"Dashboard provider env DELETE returned {status}")
status, body = dashboard_request("/api/env")
require(status == 200, f"Dashboard provider env cleanup GET returned {status}")
require(not json.loads(body)[credential_key]["is_set"], "Provider env value was not removed")

status, body = dashboard_request("/api/auth/ws-ticket", method="POST", body={})
require(status == 200, f"Dashboard WS ticket returned {status}")
dashboard_ticket = json.loads(body)["ticket"]
dashboard_cookie_header = "; ".join(
    f"{cookie.name}={cookie.value}" for cookie in dashboard_jar
)
connection = http.client.HTTPConnection("relay", 8788, timeout=8)
connection.putrequest(
    "GET", f"/api/ws?ticket={quote(dashboard_ticket, safe='')}"
)
connection.putheader("Connection", "Upgrade")
connection.putheader("Upgrade", "websocket")
connection.putheader("Sec-WebSocket-Version", "13")
connection.putheader("Sec-WebSocket-Key", base64.b64encode(secrets.token_bytes(16)).decode())
connection.putheader("Origin", dashboard_origin)
connection.putheader("Cookie", dashboard_cookie_header)
connection.endheaders()
try:
    dashboard_ws_status = connection.getresponse().status
finally:
    connection.close()
require(dashboard_ws_status == 101, "Dashboard WebSocket upgrade through Relay failed")
print(f"upstream_id={upstream_id}")
print("API smoke passed: Web, Relay auth/Origin, Hermes auth, and WebSocket 101")
print("Pinned Hermes Dashboard static/REST/login/WS and Provider env API smoke passed")
