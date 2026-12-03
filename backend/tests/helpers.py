"""Helpers shared by the API tests (fixtures are in conftest.py)."""

import re

from app import email

# https: the session cookie is Secure, so the test client only sends it over https.
BASE_URL = "https://testserver"
# The password of every user the `world` fixture creates.
PASSWORD = "Clear-issue-42"


def last_email(to: str) -> email.SentEmail:
    """The newest email sent to an address."""
    matches = [sent for sent in email.outbox if sent.to.lower() == to.lower()]
    assert matches, f"no email to {to}; outbox: {[sent.to for sent in email.outbox]}"
    return matches[-1]


def link_token(sent: email.SentEmail) -> str:
    """The token in an emailed set-password link."""
    match = re.search(r"/set-password\?token=([\w-]+)", sent.body)
    assert match, sent.body
    return match.group(1)


def otp_code(sent: email.SentEmail) -> str:
    match = re.search(r"\b(\d{6})\b", sent.body)
    assert match, sent.body
    return match.group(1)
