"""Request size limits, rate limits and response headers applied before any route runs."""

import asyncio
import math
import re
from http import HTTPStatus
from uuid import uuid4

import redis
from fastapi import HTTPException
from fastapi.responses import JSONResponse

from . import health
from .common import request_context
from .config import get_settings

MEBIBYTE = 1024 * 1024
LARGE_UPLOADS = {"/api/imports/video", "/api/imports/wastickers"}
UNLIMITED = {"/api/health", "/api/health/ready", "/api/metrics"}
# Requests per minute and address, on top of the general limit.
POST_LIMITS = {
    "/api/auth/login": 10,
    "/api/auth/register": 10,
    "/api/auth/account/delete": 10,
    "/api/auth/password/reset/request": 5,
    "/api/auth/refresh": 120,
    **dict.fromkeys([*LARGE_UPLOADS, "/api/imports/cutout/jobs"], 20),
}
UPLOAD_SUFFIXES = ("/stickers", "/stickers/jobs", "/file", "/file/jobs", "/tray-icon")
RATE_SCRIPT = """
local count = redis.call('INCR', KEYS[1])
if count == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[1]) end
return {count, redis.call('PTTL', KEYS[1])}
"""


def error_response(status, message, *, headers=None):
    return JSONResponse(
        {"message": message, "error": HTTPStatus(status).phrase, "statusCode": status},
        status_code=status,
        headers=headers,
    )


def body_limit(method, path):
    return (25 if method == "POST" and path in LARGE_UPLOADS else 11) * MEBIBYTE


def endpoint_limit(method, path):
    """The counter name and requests per minute of an endpoint that needs its own limit."""
    if method == "POST" and path in POST_LIMITS:
        return path, POST_LIMITS[path]
    if method in {"POST", "PUT"} and path.endswith(UPLOAD_SUFFIXES):
        return "upload", 20
    return None


async def rate_limited(method, path, address):
    """The response that stops this request, or nothing while it stays within its limits."""
    settings = get_settings()
    if settings.testing or method == "OPTIONS" or path in UNLIMITED:
        return None
    limits = [("all", settings.throttle_limit, settings.throttle_ttl_ms)]
    if own := endpoint_limit(method, path):
        limits.append((*own, 60_000))
    try:
        for name, maximum, window in limits:
            key = f"{settings.queue_prefix}:rate:{name}:{address}"
            # Redis calls run off the ASGI event loop.
            count, ttl = await asyncio.to_thread(health.get_redis().eval, RATE_SCRIPT, 1, key, window)
            if count > maximum:
                retry = str(max(1, math.ceil(ttl / 1000)))
                return error_response(429, "Too many requests", headers={"Retry-After": retry})
    except redis.RedisError:
        return error_response(
            503, "Request limiting is temporarily unavailable", headers={"Retry-After": "5"}
        )
    return None


class RequestSafety:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        headers = {
            key.decode("latin1").lower(): value.decode("latin1") for key, value in scope.get("headers", [])
        }
        request_id = headers.get("x-request-id", "")
        if not re.fullmatch(r"[a-zA-Z0-9._:-]{1,128}", request_id):
            request_id = str(uuid4())
        address = (scope.get("client") or (None,))[0]
        token = request_context.set(
            {
                "requestId": request_id,
                "ipAddress": address,
                "userAgent": headers.get("user-agent", "")[:500],
            }
        )

        async def response_send(message):
            if message["type"] == "http.response.start":
                message["headers"] = [
                    *message.get("headers", []),
                    (b"x-request-id", request_id.encode()),
                    (b"x-content-type-options", b"nosniff"),
                    (b"x-frame-options", b"SAMEORIGIN"),
                    (b"referrer-policy", b"no-referrer"),
                ]
            await send(message)

        try:
            path, method = scope["path"], scope["method"]
            limit = body_limit(method, path)
            try:
                size = int(headers.get("content-length", 0))
            except ValueError:
                return await error_response(400, "Invalid content length")(scope, receive, response_send)
            if size > limit:
                return await error_response(413, "Request is too large")(scope, receive, response_send)
            if stopped := await rate_limited(method, path, address or "unknown"):
                return await stopped(scope, receive, response_send)
            received = 0

            async def limited_receive():
                nonlocal received
                message = await receive()
                if message["type"] == "http.request":
                    received += len(message.get("body", b""))
                    if received > limit:
                        raise HTTPException(413, "Request is too large")
                return message

            await self.app(scope, limited_receive, response_send)
        finally:
            request_context.reset(token)
