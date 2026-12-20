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

## Dart package inputs

The resolved workspace lock records the package versions and archive checksums.
The following license texts were inspected in the locked package cache.
Distribution still requires the notices for the complete packaged graph.

| Package | Version | License |
| --- | --- | --- |
| `file_picker` | 13.6.3 | MIT |
| `windows_file_picker` | 2.2.0 | MIT. The package declares a Windows Dart plugin using Win32 COM file dialogs. |
| `file_picker_darwin`, `file_picker_linux`, `file_picker_web` | 2.7.1, 2.1.0, 4.4.0 | MIT |
| `android_file_picker`, `file_picker_platform_interface` | 2.4.1, 4.5.0 | MIT |
| `material_ui`, `cupertino_ui` | 1.14.0, 1.1.8 | BSD 3-Clause |
| `sqlite3` | 3.9.3 | MIT for the Dart package. Native SQLCipher and OpenSSL have separate terms. |
| `xml`, `petitparser` | 6.6.1, 7.3.0 | MIT |
