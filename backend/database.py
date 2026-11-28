import os
from pathlib import Path


def connect():
    import psycopg
    from psycopg.rows import dict_row

    password_file = os.getenv("DB_PASSWORD_FILE")
    password = (
        Path(password_file).read_text(encoding="utf-8").strip()
        if password_file
        else os.environ["DB_PASSWORD"]
    )
    return psycopg.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", "5432")),
        dbname=os.getenv("DB_NAME", "promptvault"),
        user=os.getenv("DB_USER", "promptvault"),
        password=password,
        connect_timeout=3,
        row_factory=dict_row,
    )


class PromptRepository:
    def list(self):
        with connect() as conn:
            return conn.execute("SELECT * FROM prompts ORDER BY id DESC").fetchall()

    def create(self, prompt):
        with connect() as conn:
            return conn.execute(
                """INSERT INTO prompts (name, category, version, content)
                VALUES (%s, %s, %s, %s) RETURNING *""",
                (prompt.name, prompt.category, prompt.version, prompt.content),
            ).fetchone()

    def delete(self, prompt_id: int) -> bool:
        with connect() as conn:
            row = conn.execute(
                "DELETE FROM prompts WHERE id = %s RETURNING id", (prompt_id,)
            ).fetchone()
            return row is not None

    def ping(self):
        with connect() as conn:
            conn.execute("SELECT 1 FROM prompts LIMIT 1")
