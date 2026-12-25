"""Create the application schema or migrate it forward. Never reset an existing database."""

from sqlalchemy import inspect, select, text, update
from sqlalchemy.orm import Session

from .db import get_engine
from .models import Base, SchemaInfo

# Version 1 shipped in 2.0.0. Each entry upgrades the previous version, in order.
MIGRATIONS: dict[int, list[str]] = {
    2: [
        "CREATE INDEX ix_audit_logs_created_at ON audit_logs (created_at)",
        "CREATE INDEX ix_jobs_completed_at ON jobs (completed_at)",
    ],
}
SCHEMA_VERSION = max(MIGRATIONS)


def initialize_database():
    engine = get_engine()
    tables = set(inspect(engine).get_table_names())
    if not tables:
        Base.metadata.create_all(engine)
        with Session(engine) as db:
            db.add(SchemaInfo(id=1, version=SCHEMA_VERSION))
            db.commit()
        return
    if tables != set(Base.metadata.tables):
        raise RuntimeError(
            "The database does not match the application schema. Use an empty application database; no data was changed."
        )
    with Session(engine) as db:
        current = db.scalar(select(SchemaInfo.version).where(SchemaInfo.id == 1))
    if current is None or not 1 <= current <= SCHEMA_VERSION:
        raise RuntimeError("Unsupported database schema version; no data was changed.")
    for version in range(current + 1, SCHEMA_VERSION + 1):
        # One transaction per step: a failed step leaves the previous version intact.
        with engine.begin() as connection:
            for statement in MIGRATIONS[version]:
                connection.execute(text(statement))
            connection.execute(update(SchemaInfo).where(SchemaInfo.id == 1).values(version=version))


if __name__ == "__main__":
    initialize_database()
