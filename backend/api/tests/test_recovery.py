"""Synthetic SQLite recovery; no network, credentials or production paths."""

import sqlite3

from accounts import AccountStore, Entitlement


def _backup(source, target):
    with sqlite3.connect(source) as source_db, sqlite3.connect(target) as target_db:
        source_db.backup(target_db)


def test_original_salt_and_backup_preserve_identity_and_state(tmp_path):
    original = tmp_path / "synthetic-original.db"
    salt = b"synthetic-original-salt"
    store = AccountStore(original, salt=salt)
    token, account = store.sign_in("synthetic-subject", now=1000)
    entitlement = Entitlement("ios", "synthetic-product", False, 2000, 1000)
    store.replace_entitlements(account.account_id, [entitlement], now=1000)
    restored_path = tmp_path / "synthetic-restored.db"
    _backup(original, restored_path)
    restored = AccountStore(restored_path, salt=salt)
    _, same = restored.sign_in("synthetic-subject", now=1100)
    assert same.account_id == account.account_id
    assert same.referral_code == account.referral_code
    assert tuple(same.entitlements) == (entitlement,)
    assert restored.account_for_session(token) == account.account_id


def test_different_salt_is_not_identity_preserving_recovery(tmp_path):
    original = tmp_path / "synthetic-original.db"
    store = AccountStore(original, salt=b"synthetic-original-salt")
    _, account = store.sign_in("synthetic-subject", now=1000)
    restored_path = tmp_path / "synthetic-wrong-salt.db"
    _backup(original, restored_path)
    restored = AccountStore(restored_path, salt=b"synthetic-different-salt")
    _, different = restored.sign_in("synthetic-subject", now=1100)
    assert different.account_id != account.account_id
    assert restored.read(account.account_id) is not None
