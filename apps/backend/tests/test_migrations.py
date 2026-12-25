from foundry.db import get_engine
from foundry.db_init import SCHEMA_VERSION, initialize_database
from sqlalchemy import inspect, text


def indexes(table):
    return {index["name"] for index in inspect(get_engine()).get_indexes(table)}


def test_the_released_schema_is_migrated_without_losing_data(client, owner):
    with get_engine().begin() as connection:
        connection.execute(text("DROP INDEX ix_audit_logs_created_at"))
        connection.execute(text("DROP INDEX ix_jobs_completed_at"))
        connection.execute(text("UPDATE schema_info SET version = 1"))

    initialize_database()

    assert "ix_audit_logs_created_at" in indexes("audit_logs")
    assert "ix_jobs_completed_at" in indexes("jobs")
    with get_engine().connect() as connection:
        assert connection.scalar(text("SELECT version FROM schema_info")) == SCHEMA_VERSION
        assert connection.scalar(text("SELECT count(*) FROM users")) == 1
