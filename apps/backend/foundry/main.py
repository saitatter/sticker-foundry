from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy.exc import IntegrityError

from . import (
    __version__,
    account,
    admin,
    auth,
    collaboration,
    health,
    imports,
    jobs,
    packs,
    public,
    sync,
    teams,
)
from .config import get_settings
from .safety import RequestSafety, error_response


def create_app():
    config = get_settings()
    app = FastAPI(
        title="Sticker Foundry API",
        version=__version__,
        docs_url="/api/docs",
        openapi_url="/api/openapi.json",
        redoc_url=None,
    )
    app.add_middleware(RequestSafety)
    app.add_middleware(
        CORSMiddleware,
        allow_origins=config.origins,
        allow_credentials=True,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
        allow_headers=[
            "Authorization",
            "Content-Type",
            "If-Match",
            "If-None-Match",
            "X-Refresh-Cookie",
            "X-Request-ID",
        ],
        expose_headers=["ETag", "Retry-After", "Content-Disposition", "X-Request-ID"],
    )

    @app.exception_handler(HTTPException)
    async def http_error(request: Request, error: HTTPException):
        return error_response(error.status_code, error.detail, headers=error.headers)

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, error: RequestValidationError):
        messages = [f"{'.'.join(map(str, item['loc'][1:]))}: {item['msg']}" for item in error.errors()]
        return error_response(400, messages)

    @app.exception_handler(FileNotFoundError)
    async def missing_file(request: Request, error: FileNotFoundError):
        return error_response(404, "Media file not found")

    @app.exception_handler(IntegrityError)
    async def conflict(request: Request, error: IntegrityError):
        return error_response(409, "This action conflicts with existing data")

    for api in [
        auth.router,
        account.router,
        imports.router,
        admin.public_router,
        admin.router,
        packs.router,
        public.router,
        sync.router,
        collaboration.router,
        teams.router,
        jobs.router,
        health.router,
    ]:
        app.include_router(api, prefix="/api")
    return app


app = create_app()
