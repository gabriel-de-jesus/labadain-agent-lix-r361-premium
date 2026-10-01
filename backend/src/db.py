import os
from contextlib import contextmanager
from typing import List, Optional, Tuple
import hashlib
import secrets
import time

from dotenv import load_dotenv
import psycopg
from psycopg.rows import dict_row


_ = load_dotenv()
DATABASE_URL = os.getenv("DATABASE_URL")
if not DATABASE_URL:
    # Fail fast in a clear way if the DB URL is not configured.
    # Keep the secret in the environment (e.g. .env), never hard-code it.
    raise RuntimeError("DATABASE_URL environment variable is required for PostgreSQL connection")


def _init_schema(conn: psycopg.Connection) -> None:
    # Store timestamps as UNIX seconds (BIGINT) to keep existing API behavior.
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS users (
            id BIGSERIAL PRIMARY KEY,
            email TEXT UNIQUE NOT NULL,
            name TEXT NOT NULL,
            password TEXT NOT NULL,
            salt TEXT NOT NULL DEFAULT '',
            auth_provider TEXT NOT NULL DEFAULT 'local',
            avatar_url TEXT,
            provider_id TEXT NOT NULL DEFAULT '',
            is_active BOOLEAN NOT NULL DEFAULT FALSE,
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT)
        );
        """
    )
    # Ensure old deployments using `users_history` are smoothly migrated
    # to the new `user_history` table name while preserving data.
    conn.execute("ALTER TABLE IF EXISTS users_history RENAME TO user_history;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS user_history (
            id BIGSERIAL PRIMARY KEY,
            user_id BIGINT,
            email TEXT NOT NULL,
            name TEXT NOT NULL,
            auth_provider TEXT NOT NULL,
            avatar_url TEXT,
            provider_id TEXT,
            is_active BOOLEAN,
            created_at BIGINT,
            deleted_at BIGINT NOT NULL
        );
        """
    )
    # Backfill for deployments that created users table before these columns were added
    conn.execute("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS auth_provider TEXT NOT NULL DEFAULT 'local';")
    conn.execute("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS avatar_url TEXT;")
    conn.execute("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS provider_id TEXT NOT NULL DEFAULT '';" )
    conn.execute("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT FALSE;")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS chats (
            id BIGSERIAL PRIMARY KEY,
            user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            updated_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT),
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT)
        );
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS messages (
            id BIGSERIAL PRIMARY KEY,
            chat_id BIGINT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            client_ip TEXT,
            cache_info TEXT,
            user_agent TEXT,
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT)
        );
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS tokens (
            token TEXT PRIMARY KEY,
            user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT)
        );
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS email_confirmations (
            token TEXT PRIMARY KEY,
            user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT)
        );
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS chat_history (
            id BIGSERIAL PRIMARY KEY,
            chat_id BIGINT,
            user_id BIGINT,
            title TEXT NOT NULL,
            updated_at BIGINT NOT NULL,
            created_at BIGINT NOT NULL,
            deleted_at BIGINT
        );
        """
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS message_history (
            id BIGSERIAL PRIMARY KEY,
            message_id BIGINT,
            chat_id BIGINT,
            user_id BIGINT,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            client_ip TEXT,
            cache_info TEXT,
            user_agent TEXT,
            created_at BIGINT NOT NULL,
            deleted_at BIGINT
        );
        """
    )
    # Backfill for deployments created before client_ip/cache_info/user_agent were added
    conn.execute("ALTER TABLE IF EXISTS messages ADD COLUMN IF NOT EXISTS client_ip TEXT;")
    conn.execute("ALTER TABLE IF EXISTS messages ADD COLUMN IF NOT EXISTS cache_info TEXT;")
    conn.execute("ALTER TABLE IF EXISTS messages ADD COLUMN IF NOT EXISTS user_agent TEXT;")
    conn.execute("ALTER TABLE IF EXISTS message_history ADD COLUMN IF NOT EXISTS client_ip TEXT;")
    conn.execute("ALTER TABLE IF EXISTS message_history ADD COLUMN IF NOT EXISTS cache_info TEXT;")
    conn.execute("ALTER TABLE IF EXISTS message_history ADD COLUMN IF NOT EXISTS user_agent TEXT;")
    # Ensure deleted_at columns allow NULL so we can log snapshots for
    # active chats/messages and only set deleted_at when a chat is removed.
    conn.execute("ALTER TABLE IF EXISTS chat_history ALTER COLUMN deleted_at DROP NOT NULL;")
    conn.execute("ALTER TABLE IF EXISTS message_history ALTER COLUMN deleted_at DROP NOT NULL;")
    
    # Create message_interactions table to track likes, dislikes, copies, and shares
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS message_interactions (
            id BIGSERIAL PRIMARY KEY,
            message_id BIGINT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
            user_id BIGINT REFERENCES users(id) ON DELETE SET NULL,
            interaction_type TEXT NOT NULL,
            created_at BIGINT NOT NULL DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT),
            UNIQUE(message_id, user_id, interaction_type)
        );
        """
    )
    
    # Create index for faster lookups
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_message_interactions_message_id ON message_interactions(message_id);"
    )
    
    conn.commit()


def init_db() -> None:
    """Initialise PostgreSQL schema if not present.

    Called once at startup from the FastAPI app. Uses a single
    privileged connection to create tables idempotently.
    """
    with psycopg.connect(DATABASE_URL, row_factory=dict_row) as conn:
        _init_schema(conn)


@contextmanager
def get_conn():
    """Yield a PostgreSQL connection with dict-style rows.

    Using a context manager ensures connections are closed promptly.
    All queries use parameter binding to avoid SQL injection.
    """
    conn = psycopg.connect(DATABASE_URL, row_factory=dict_row)
    try:
        yield conn
    finally:
        conn.close()


def _hash_password(password: str, salt: str) -> str:
    return hashlib.sha256((salt + password).encode("utf-8")).hexdigest()


def create_user(email: str, name: str, password: str) -> Optional[dict]:
    with get_conn() as conn:
        try:
            salt = secrets.token_hex(16)
            pwd_hash = _hash_password(password, salt)
            cur = conn.execute(
                "INSERT INTO users (email, name, password, salt, auth_provider) VALUES (%s, %s, %s, %s, 'local') RETURNING id, is_active",
                (email, name, pwd_hash, salt),
            )
            conn.commit()
            row = cur.fetchone()
            user_id = row["id"]
            is_active = row.get("is_active", False)
            return {"id": user_id, "email": email, "name": name, "is_active": is_active}
        except Exception:
            return None


def _upsert_external_user(
    email: str,
    name: str,
    avatar_url: Optional[str],
    provider_id: str,
    provider: str,
) -> Optional[dict]:
    """Create or update a user authenticated via an external provider.

    This is used for providers like Google or Apple. We do not require
    a local password for these flows; instead, a random password hash is
    stored to satisfy the NOT NULL constraint but is never used for
    login. The `auth_provider` column records which identity provider is
    backing the account.
    """
    with get_conn() as conn:
        # Try to find an existing user by email
        cur = conn.execute(
            "SELECT id, email, name, avatar_url FROM users WHERE email = %s",
            (email,),
        )
        row = cur.fetchone()

        if row:
            # Preserve an existing display name for returning users.
            # Many identity providers (especially Apple) only send the real
            # name on first consent and later logins may not include it. To
            # avoid overwriting a good, previously stored name with a
            # fallback (like the local-part of a relay email), keep the
            # existing name when a user record already exists.
            current_name = row.get("name") or name

            # Update avatar and provider data if needed, and ensure external
            # provider users are active.
            conn.execute(
                "UPDATE users SET name = %s, auth_provider = %s, avatar_url = COALESCE(%s, avatar_url), provider_id = COALESCE(%s, provider_id), is_active = TRUE WHERE id = %s",
                (current_name, provider, avatar_url, provider_id, row["id"]),
            )
            conn.commit()
            return {
                "id": row["id"],
                "email": row["email"],
                "name": current_name,
                "avatar_url": avatar_url or row.get("avatar_url"),
                "is_active": True,
            }

        # Create a new Google-backed user
        salt = secrets.token_hex(16)
        # Store a random password hash that will never be used directly
        random_password = secrets.token_hex(32)
        pwd_hash = _hash_password(random_password, salt)
        cur = conn.execute(
            """
            INSERT INTO users (email, name, password, salt, auth_provider, avatar_url, provider_id, is_active)
            VALUES (%s, %s, %s, %s, %s, %s, %s, TRUE)
            RETURNING id, avatar_url, is_active
            """,
            (email, name, pwd_hash, salt, provider, avatar_url, provider_id),
        )
        conn.commit()
        new_row = cur.fetchone()
        return {
            "id": new_row["id"],
            "email": email,
            "name": name,
            "avatar_url": new_row.get("avatar_url"),
            "is_active": new_row.get("is_active", True),
        }


def upsert_google_user(email: str, name: str, avatar_url: Optional[str] = None, provider_id: str = "") -> Optional[dict]:
    """Create or update a user authenticated via Google."""
    return _upsert_external_user(email, name, avatar_url, provider_id, "google")


def upsert_apple_user(email: str, name: str, avatar_url: Optional[str] = None, provider_id: str = "") -> Optional[dict]:
    """Create or update a user authenticated via Apple."""
    return _upsert_external_user(email, name, avatar_url, provider_id, "apple")


def verify_user(email: str, password: str) -> Optional[dict]:
    with get_conn() as conn:
        cur = conn.execute(
            "SELECT id, email, name, password, salt, is_active FROM users WHERE email = %s",
            (email,)
        )
        row = cur.fetchone()
        if not row:
            return None

        db_hash = row["password"]
        salt = row["salt"] if "salt" in row.keys() else ""

        # Support legacy plain-text passwords (no salt) by falling back when salt is empty
        if salt:
            candidate = _hash_password(password, salt)
            if candidate != db_hash:
                return None
        else:
            if password != db_hash:
                return None
        is_active = row.get("is_active", True)
        return {"id": row["id"], "email": row["email"], "name": row["name"], "is_active": is_active}


def get_user_by_email(email: str) -> Optional[dict]:
    """Return basic user info by email, or None if not found."""
    with get_conn() as conn:
        cur = conn.execute(
            "SELECT id, email, name, is_active FROM users WHERE email = %s",
            (email,),
        )
        row = cur.fetchone()
        if not row:
            return None
        return {
            "id": row["id"],
            "email": row["email"],
            "name": row["name"],
            "is_active": row.get("is_active", True),
        }


def create_token(user_id: int) -> str:
    token = secrets.token_hex(32)
    with get_conn() as conn:
        conn.execute(
            "INSERT INTO tokens (token, user_id) VALUES (%s, %s)",
            (token, user_id)
        )
        conn.commit()
    return token


def get_user_by_token(token: str) -> Optional[dict]:
    with get_conn() as conn:
        cur = conn.execute(
            """
            SELECT u.id, u.email, u.name, u.is_active
            FROM tokens t
            JOIN users u ON u.id = t.user_id
            WHERE t.token = %s
            """,
            (token,)
        )
        row = cur.fetchone()
        if not row:
            return None
        return {
            "id": row["id"],
            "email": row["email"],
            "name": row["name"],
            "is_active": row.get("is_active", True),
        }


def create_email_confirmation_token(user_id: int) -> str:
    token = secrets.token_hex(32)
    with get_conn() as conn:
        conn.execute(
            "INSERT INTO email_confirmations (token, user_id) VALUES (%s, %s)",
            (token, user_id),
        )
        conn.commit()
    return token


def confirm_user_email(token: str) -> Optional[dict]:
    """Mark user as active if the confirmation token exists.

    Returns the updated user dict on success, or None if the token is invalid.
    """
    with get_conn() as conn:
        cur = conn.execute(
            "SELECT user_id FROM email_confirmations WHERE token = %s",
            (token,),
        )
        row = cur.fetchone()
        if not row:
            return None

        user_id = row["user_id"]
        conn.execute(
            "UPDATE users SET is_active = TRUE WHERE id = %s",
            (user_id,),
        )
        conn.execute(
            "DELETE FROM email_confirmations WHERE token = %s",
            (token,),
        )
        conn.commit()

        user_cur = conn.execute(
            "SELECT id, email, name, is_active FROM users WHERE id = %s",
            (user_id,),
        )
        user_row = user_cur.fetchone()
        if not user_row:
            return None
        return {
            "id": user_row["id"],
            "email": user_row["email"],
            "name": user_row["name"],
            "is_active": user_row.get("is_active", True),
        }


def delete_user(user_id: int) -> None:
    """Delete a user and all dependent records.

    Before deletion, archive the user row into user_history so we
    retain a minimal audit trail. We also archive all of the user's
    chats and messages into the corresponding history tables, similar
    to delete_chat(), before letting ON DELETE CASCADE clean up the
    live records.
    """
    with get_conn() as conn:
        # Use a single deletion timestamp for the user and their data
        deleted_at = int(time.time())

        # Snapshot current user into history table if present
        cur = conn.execute(
            "SELECT id, email, name, auth_provider, avatar_url, provider_id, is_active, created_at FROM users WHERE id = %s",
            (user_id,),
        )
        row = cur.fetchone()
        if row:
            conn.execute(
                """
                INSERT INTO user_history (user_id, email, name, auth_provider, avatar_url, provider_id, is_active, created_at, deleted_at)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)
                """,
                (
                    row["id"],
                    row["email"],
                    row["name"],
                    row["auth_provider"],
                    row.get("avatar_url"),
                    row.get("provider_id"),
                    row.get("is_active"),
                    row.get("created_at"),
                    deleted_at,
                ),
            )

        # Snapshot all chats and messages for this user into history tables
        chats_cur = conn.execute(
            "SELECT id, user_id, title, updated_at, created_at FROM chats WHERE user_id = %s",
            (user_id,),
        )
        chats = chats_cur.fetchall()

        for chat_row in chats:
            # Archive chat
            conn.execute(
                """
                INSERT INTO chat_history (chat_id, user_id, title, updated_at, created_at, deleted_at)
                VALUES (%s, %s, %s, %s, %s, %s)
                """,
                (
                    chat_row["id"],
                    chat_row["user_id"],
                    chat_row["title"],
                    chat_row["updated_at"],
                    chat_row["created_at"],
                    deleted_at,
                ),
            )

            # Archive messages for this chat
            msg_cur = conn.execute(
                "SELECT id, role, content, client_ip, cache_info, user_agent, created_at FROM messages WHERE chat_id = %s ORDER BY id ASC",
                (chat_row["id"],),
            )
            for m in msg_cur.fetchall():
                conn.execute(
                    """
                    INSERT INTO message_history (message_id, chat_id, user_id, role, content, client_ip, cache_info, user_agent, created_at, deleted_at)
                    VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                    """,
                    (
                        m["id"],
                        chat_row["id"],
                        chat_row["user_id"],
                        m["role"],
                        m["content"],
                        m.get("client_ip"),
                        m.get("cache_info"),
                        m.get("user_agent"),
                        m["created_at"],
                        deleted_at,
                    ),
                )

        conn.execute("DELETE FROM users WHERE id = %s", (user_id,))
        conn.commit()


def update_user_name(user_id: int, name: str) -> Optional[dict]:
    """Update a user's display name and return the updated record.

    This is used by profile-edit flows so that users can change how
    their name appears in the application without affecting their
    authentication credentials.
    """
    with get_conn() as conn:
        conn.execute(
            "UPDATE users SET name = %s WHERE id = %s",
            (name, user_id),
        )
        conn.commit()

        cur = conn.execute(
            "SELECT id, email, name, avatar_url, is_active FROM users WHERE id = %s",
            (user_id,),
        )
        row = cur.fetchone()
        if not row:
            return None
        return {
            "id": row["id"],
            "email": row["email"],
            "name": row["name"],
            "avatar_url": row.get("avatar_url"),
            "is_active": row.get("is_active", True),
        }


def save_chat(
    user_id: int,
    messages: List[dict],
    chat_id: Optional[int] = None,
    client_ip: Optional[str] = None,
    cache_info: Optional[str] = None,
    user_agent: Optional[str] = None,
) -> Tuple[int, int, List[dict]]:
    title = messages[0].get("content", "New Chat")[:80] if messages else "New Chat"
    with get_conn() as conn:
        if chat_id:
            conn.execute(
                "UPDATE chats SET title = %s, updated_at = EXTRACT(EPOCH FROM NOW())::BIGINT WHERE id = %s AND user_id = %s",
                (title, chat_id, user_id)
            )
            conn.execute("DELETE FROM messages WHERE chat_id = %s", (chat_id,))
        else:
            cur = conn.execute(
                "INSERT INTO chats (user_id, title) VALUES (%s, %s) RETURNING id",
                (user_id, title)
            )
            chat_id = cur.fetchone()["id"]
        for m in messages:
            conn.execute(
                "INSERT INTO messages (chat_id, role, content, client_ip, cache_info, user_agent) VALUES (%s, %s, %s, %s, %s, %s)",
                (
                    chat_id,
                    m.get("role", "assistant"),
                    m.get("content", ""),
                    client_ip,
                    cache_info,
                    user_agent,
                ),
            )
        conn.commit()
        cur = conn.execute("SELECT updated_at FROM chats WHERE id = %s", (chat_id,))
        updated = cur.fetchone()["updated_at"]

        # Return messages with their database IDs so the frontend can
        # associate interactions (likes, shares, etc.) with specific rows.
        msgs_cur = conn.execute(
            "SELECT id, role, content FROM messages WHERE chat_id = %s ORDER BY id ASC",
            (chat_id,)
        )
        stored_messages = [
            {"id": m["id"], "role": m["role"], "content": m["content"]}
            for m in msgs_cur.fetchall()
        ]

        return chat_id, int(updated) * 1000, stored_messages


def list_chats(user_id: int) -> List[dict]:
    with get_conn() as conn:
        cur = conn.execute(
            "SELECT id, title, updated_at FROM chats WHERE user_id = %s ORDER BY updated_at DESC",
            (user_id,)
        )
        chats = []
        for row in cur.fetchall():
            chat_id = row["id"]
            msgs_cur = conn.execute(
                "SELECT id, role, content FROM messages WHERE chat_id = %s ORDER BY id ASC",
                (chat_id,)
            )
            messages = [
                {"id": m["id"], "role": m["role"], "content": m["content"]}
                for m in msgs_cur.fetchall()
            ]
            chats.append({
                "id": chat_id,
                "title": row["title"],
                "updatedAt": int(row["updated_at"]) * 1000,
                "messages": messages,
            })
        return chats


def delete_chat(user_id: int, chat_id: int) -> bool:
    with get_conn() as conn:
        # Load the chat to confirm ownership and capture its data.
        chat_cur = conn.execute(
            "SELECT id, user_id, title, updated_at, created_at FROM chats WHERE id = %s AND user_id = %s",
            (chat_id, user_id),
        )
        chat_row = chat_cur.fetchone()
        if not chat_row:
            return False

        # Load all messages for this chat before deleting.
        msg_cur = conn.execute(
            "SELECT id, role, content, client_ip, cache_info, user_agent, created_at FROM messages WHERE chat_id = %s ORDER BY id ASC",
            (chat_id,)
        )
        messages = msg_cur.fetchall()

        # Use a single deletion timestamp for chat and its messages.
        deleted_at = int(time.time())

        # Archive chat into history table.
        conn.execute(
            """
            INSERT INTO chat_history (chat_id, user_id, title, updated_at, created_at, deleted_at)
            VALUES (%s, %s, %s, %s, %s, %s)
            """,
            (
                chat_row["id"],
                chat_row["user_id"],
                chat_row["title"],
                chat_row["updated_at"],
                chat_row["created_at"],
                deleted_at,
            ),
        )

        # Archive messages into history table.
        for m in messages:
            conn.execute(
                """
                INSERT INTO message_history (message_id, chat_id, user_id, role, content, client_ip, cache_info, user_agent, created_at, deleted_at)
                VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                """,
                (
                    m["id"],
                    chat_row["id"],
                    chat_row["user_id"],
                    m["role"],
                    m["content"],
                    m.get("client_ip"),
                    m.get("cache_info"),
                    m.get("user_agent"),
                    m["created_at"],
                    deleted_at,
                ),
            )

        # Delete original records. Messages will also be removed by FK cascade,
        # but we delete explicitly for clarity.
        conn.execute("DELETE FROM messages WHERE chat_id = %s", (chat_id,))
        cur = conn.execute(
            "DELETE FROM chats WHERE id = %s AND user_id = %s",
            (chat_id, user_id),
        )
        conn.commit()
        return cur.rowcount > 0


def record_message_interaction(message_id: int, user_id: Optional[int], interaction_type: str, action: str = "add") -> bool:
    """Record or clear a user interaction with a message.

    For "add" actions, we upsert a row for the given message/user/type.
    For "remove" actions, we delete that row (only when user_id is set
    so we don't accidentally clear anonymous aggregates).

    For mutually exclusive reactions ("like" vs "dislike") we always
    keep only the last one: recording a like removes any existing
    dislike for the same (message_id, user_id), and vice versa.
    """
    with get_conn() as conn:
        try:
            if action == "remove":
                # Only clear interactions for identified users; for
                # anonymous users (user_id is None) we cannot safely
                # distinguish between individuals.
                if user_id is None:
                    return True

                conn.execute(
                    """
                    DELETE FROM message_interactions
                    WHERE message_id = %s AND user_id = %s AND interaction_type = %s
                    """,
                    (message_id, user_id, interaction_type),
                )
            else:
                # For like/dislike, enforce mutual exclusivity per user
                if user_id is not None and interaction_type in ("like", "dislike"):
                    opposite = "dislike" if interaction_type == "like" else "like"
                    conn.execute(
                        """
                        DELETE FROM message_interactions
                        WHERE message_id = %s AND user_id = %s AND interaction_type = %s
                        """,
                        (message_id, user_id, opposite),
                    )

                conn.execute(
                    """
                    INSERT INTO message_interactions (message_id, user_id, interaction_type)
                    VALUES (%s, %s, %s)
                    ON CONFLICT (message_id, user_id, interaction_type) DO NOTHING
                    """,
                    (message_id, user_id, interaction_type),
                )

            conn.commit()
            return True
        except Exception as e:
            print(f"[ERROR] Failed to record interaction (action={action}): {e}")
            return False


def get_message_interaction_counts(message_id: int) -> dict:
    """Get the count of all interaction types for a message.
    
    Args:
        message_id: The ID of the message
    
    Returns:
        A dictionary with counts for each interaction type
    """
    with get_conn() as conn:
        cur = conn.execute(
            """
            SELECT interaction_type, COUNT(*) as count
            FROM message_interactions
            WHERE message_id = %s
            GROUP BY interaction_type
            """,
            (message_id,),
        )
        rows = cur.fetchall()
        
        # Initialize with zeros
        counts = {
            'likes': 0,
            'dislikes': 0,
            'copies': 0,
        }
        
        # Update with actual counts
        for row in rows:
            interaction_type = row['interaction_type']
            count = row['count']
            if interaction_type == 'like':
                counts['likes'] = count
            elif interaction_type == 'dislike':
                counts['dislikes'] = count
            elif interaction_type == 'copy':
                counts['copies'] = count
        
        return counts
