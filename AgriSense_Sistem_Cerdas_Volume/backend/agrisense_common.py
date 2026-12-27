# -*- coding: utf-8 -*-
"""Fungsi bersama: pemuat .env dan klien Firebase REST (Auth + Realtime Database)."""
from __future__ import annotations

import getpass
import math
import os
import time
from pathlib import Path

import requests

DB_URL_DEFAULT = (
    "https://agrisense-iot-d8342-default-rtdb."
    "asia-southeast1.firebasedatabase.app"
)
AUTH_URL = "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword"
REFRESH_URL = "https://securetoken.googleapis.com/v1/token"
ROOT_PATH = "agrisense"


def load_dotenv(path: Path | None = None) -> None:
    """Baca KEY=VALUE dari .env (folder kerja, lalu folder induk)."""
    candidates = [path] if path else [Path(".env"), Path(__file__).resolve().parent.parent / ".env"]
    for p in candidates:
        if p and p.exists():
            for raw in p.read_text(encoding="utf-8").splitlines():
                line = raw.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, value = line.split("=", 1)
                key, value = key.strip(), value.strip().strip('"').strip("'")
                if key and key not in os.environ:
                    os.environ[key] = value
            return


def is_number(value) -> bool:
    if isinstance(value, bool) or value is None:
        return False
    try:
        return math.isfinite(float(value))
    except (TypeError, ValueError):
        return False


def get_credentials():
    load_dotenv()
    api_key = os.getenv("FIREBASE_API_KEY", "").strip()
    email = os.getenv("FIREBASE_EMAIL", "").strip()
    password = os.getenv("FIREBASE_PASSWORD", "")
    db_url = os.getenv("FIREBASE_DB_URL", DB_URL_DEFAULT).strip()
    if not api_key:
        api_key = input("Firebase Web API Key: ").strip()
    if not email:
        email = input("Email akun Firebase: ").strip()
    if not password:
        password = getpass.getpass("Password akun Firebase: ")
    if not all([api_key, email, password, db_url]):
        raise ValueError("Kredensial Firebase belum lengkap.")
    return api_key, email, password, db_url


class FirebaseREST:
    """Klien minimal Firebase Auth + Realtime Database (REST)."""

    def __init__(self, api_key, email, password, db_url, auth_url=AUTH_URL, refresh_url=REFRESH_URL):
        self.api_key, self.email, self.password = api_key, email, password
        self.db_url = db_url.rstrip("/")
        self.auth_url, self.refresh_url = auth_url, refresh_url
        self.session = requests.Session()
        self.id_token = None
        self.refresh_token = None
        self.expires_at = 0.0
        self.login()

    def login(self):
        r = self.session.post(
            self.auth_url, params={"key": self.api_key},
            json={"email": self.email, "password": self.password, "returnSecureToken": True},
            timeout=25,
        )
        if not r.ok:
            try:
                detail = r.json().get("error", {}).get("message", r.text)
            except Exception:
                detail = r.text
            raise RuntimeError(f"Login Firebase gagal: {detail}")
        d = r.json()
        self.id_token, self.refresh_token = d["idToken"], d["refreshToken"]
        self.expires_at = time.time() + int(d.get("expiresIn", 3600)) - 120
        print("Login Firebase berhasil.")

    def _refresh(self):
        r = self.session.post(
            self.refresh_url, params={"key": self.api_key},
            data={"grant_type": "refresh_token", "refresh_token": self.refresh_token},
            timeout=25,
        )
        if not r.ok:
            self.login()
            return
        d = r.json()
        self.id_token, self.refresh_token = d["id_token"], d["refresh_token"]
        self.expires_at = time.time() + int(d.get("expires_in", 3600)) - 120

    def _url(self, path):
        return f"{self.db_url}/{ROOT_PATH}/{path.strip('/')}.json"

    def _call(self, method, path, **kw):
        if time.time() >= self.expires_at:
            self._refresh()
        r = self.session.request(method, self._url(path), params={"auth": self.id_token}, timeout=25, **kw)
        if r.status_code == 401:
            self.login()
            r = self.session.request(method, self._url(path), params={"auth": self.id_token}, timeout=25, **kw)
        if not r.ok:
            raise RuntimeError(f"Firebase {method} {path} gagal: HTTP {r.status_code} {r.text[:300]}")
        return r.json()

    def get(self, path):
        return self._call("GET", path)

    def put(self, path, data):
        return self._call("PUT", path, json=data)
