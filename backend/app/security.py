"""Passwords and tokens (NFR-SEC-04).

Passwords are hashed with Argon2id; the database stores only the hash.
Session, reset and invitation tokens are random strings given to the browser
or emailed; the database stores only their SHA-256, so a leaked table does
not let anyone sign in.
"""

import hashlib
import re
import secrets

from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError

# argon2-cffi's defaults are Argon2id with the RFC 9106 "low memory" profile.
_hasher = PasswordHasher()

# Used when no account matches, so a wrong username takes as long as a wrong
# password and response times do not reveal which accounts exist.
_DUMMY_HASH = _hasher.hash("not-a-real-password-0")

# The most common passwords that pass the length/letter/digit rule.
COMMON_PASSWORDS = frozenset(
    {
        "password1",
        "password12",
        "password123",
        "passw0rd",
        "abc12345",
        "abcd1234",
        "qwerty123",
        "qwerty12",
        "iloveyou1",
        "welcome1",
        "welcome123",
        "admin123",
        "letmein1",
        "monkey123",
        "dragon123",
        "football1",
        "baseball1",
        "sunshine1",
        "princess1",
        "123456789a",
        "a123456789",
        "1q2w3e4r",
        "1qaz2wsx",
        "zaq12wsx",
        "trustno1",
        "bangladesh1",
        "dhaka1234",
    }
)


def password_problem(password: str) -> str | None:
    """The SRS 8.1.4 password rule. Returns the form message, or None if fine.

    Checked here, not in the database: the database never sees the password.
    """
    if not 8 <= len(password) <= 128:
        return "Password must be 8–128 characters"
    if not re.search(r"[A-Za-z]", password) or not re.search(r"[0-9]", password):
        return "Password must contain at least one letter and one digit"
    if password.lower() in COMMON_PASSWORDS:
        return "This password is too common. Please choose another"
    return None


def hash_password(password: str) -> str:
    return _hasher.hash(password)


def verify_password(password_hash: str | None, password: str) -> bool:
    """True if the password matches. A missing hash takes as long as a miss."""
    try:
        return _hasher.verify(password_hash or _DUMMY_HASH, password) and password_hash is not None
    except (VerificationError, InvalidHashError):
        return False


def new_token() -> str:
    """A random token for a cookie or an emailed link (256 bits)."""
    return secrets.token_urlsafe(32)


def token_hash(token: str) -> str:
    """What the database stores for a token: SHA-256, hex."""
    return hashlib.sha256(token.encode()).hexdigest()
