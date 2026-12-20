# W02 native import storage

The app keeps selected-file imports in a dedicated in-memory SQLite database
when the authenticated host supplies no protected project key. These imports
last for the app session, with a 32 MiB input cap. The app uses no plaintext
SQLite file or raw file spool for this route.

Persistent imports use a separate project-scoped encrypted SQLite file. The
host must provide the same project-specific random 256-bit key from protected
OS storage on later opens. Import and query operations still check the
authenticated app owner and current dataset authorization. Missing keys,
missing SQLCipher support and unreadable databases fail closed. The app does
not reopen an earlier plaintext file. The previous plaintext storage design
requires a separate migration review if artifacts from it exist.

The app selects the SQLCipher community build through the existing pinned
`sqlite3 3.9.3` asset hook. This is a native artifact choice. Clean Windows
delivery still needs review of the exact SQLCipher and OpenSSL assets,
licenses, notices and prerequisites, and a test with the intended runner.
No native asset build, file-encryption fixture or Windows runtime was run in
S06. The fixture for denied persistence without a key was authored only.

- [sqlite3 asset hook options](https://github.com/simolus3/sqlite3.dart/blob/sqlite3-3.9.3/sqlite3/doc/hook.md)
- [Drift encrypted storage guidance](https://drift.simonbinder.eu/platforms/encryption/)
- [SQLCipher source and license](https://github.com/sqlcipher/sqlcipher)
