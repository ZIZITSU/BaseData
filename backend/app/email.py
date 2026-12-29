"""Outgoing email: sign-up codes, links and complaint receipts.

In development every email goes to Mailpit (http://localhost:8025). With no
SMTP host set (the tests), emails are appended to `outbox` instead.

Emails are sent after the database work is committed. If sending fails the
error is logged and the request still succeeds: the user can ask for a new
code or link, which is better than undoing a sign-up or a complaint.
"""

import logging
import smtplib
from dataclasses import dataclass
from email.message import EmailMessage

from app.config import get_settings

logger = logging.getLogger(__name__)


@dataclass
class SentEmail:
    to: str
    subject: str
    body: str


outbox: list[SentEmail] = []


def send_email(to: str, subject: str, body: str) -> bool:
    """Send one email; False if the mail server refused it or was unreachable."""
    settings = get_settings()
    if not settings.smtp_host:
        outbox.append(SentEmail(to, subject, body))
        return True

    message = EmailMessage()
    message["From"] = settings.mail_from
    message["To"] = to
    message["Subject"] = subject
    message.set_content(body)
    try:
        smtp_cls = smtplib.SMTP_SSL if settings.smtp_port == 465 else smtplib.SMTP
        with smtp_cls(settings.smtp_host, settings.smtp_port, timeout=10) as smtp:
            if settings.smtp_use_tls and settings.smtp_port != 465:
                smtp.starttls()
            if settings.smtp_username and settings.smtp_password:
                smtp.login(settings.smtp_username, settings.smtp_password)
            smtp.send_message(message)
    except (OSError, smtplib.SMTPException):
        logger.exception("could not send email %r", subject)
        return False
    return True
