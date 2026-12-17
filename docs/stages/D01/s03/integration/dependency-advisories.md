# D01/S03 dependency advisory audit

**Queried:** 2026-12-17 16:48:24 UTC. **Source:** Pub.dev official per-package advisory API, backed by the GitHub Advisory Database (`https://pub.dev/api/packages/{package}/advisories`).

## Coverage and result

- Exact pinned lock graph: **85 hosted packages**, including transitive dependencies.
- API response: HTTP 200 for every package; zero request errors.
- Locked-version advisory findings: **0**. No advisories were returned for any of the 85 locked packages at the query time; therefore no locked version was affected in this feed response.
- Every no-advisory response carries Pub.dev’s `advisoriesUpdated` sentinel `1970-01-01T00:00:00.000`; this is retained verbatim in the attached JSON response log.
- Control query for `http` (not present in this lockfile) returned HTTP 200 with GHSA-4rgh-jx4f-qfcq / CVE-2020-35669 and a feed update timestamp of 2026-05-04. This confirms the endpoint returned populated advisory data; the vulnerable `http` package is not part of the resolved graph.
- `pubspec.lock` SHA-256 before and after resolution: `f3e118e432b042a4385386c489d3ff24c623e0438bfa877f30c44aa42650a66d`; no lockfile changes. No `ignored_advisories` entry was found in `pubspec.yaml` or `pubspec.lock`.

## Resolution command

`/workspace/flutter-sdk/flutter/bin/flutter pub get --enforce-lockfile` — exit 0. Output resolved the existing lock and reported newer versions available for eight packages; it did not change the lockfile. This command was used for lock-preserving dependency resolution, not as the advisory coverage source.

## Locked hosted packages

All listed exact versions had zero advisories in the API response at query time.

| Package | Locked version | API status | Advisories |
| --- | --- | ---: | ---: |
| `_fe_analyzer_shared` | `92.0.0` | 200 | 0 |
| `analyzer` | `9.0.0` | 200 | 0 |
| `args` | `2.7.0` | 200 | 0 |
| `async` | `2.13.1` | 200 | 0 |
| `boolean_selector` | `2.1.2` | 200 | 0 |
| `characters` | `1.4.1` | 200 | 0 |
| `cli_config` | `0.2.0` | 200 | 0 |
| `cli_util` | `0.6.2` | 200 | 0 |
| `code_assets` | `2.2.0` | 200 | 0 |
| `collection` | `1.19.1` | 200 | 0 |
| `convert` | `3.1.2` | 200 | 0 |
| `coverage` | `1.16.2` | 200 | 0 |
| `crypto` | `3.0.8` | 200 | 0 |
| `drift` | `2.36.0` | 200 | 0 |
| `drift_flutter` | `0.3.1` | 200 | 0 |
| `ffi` | `2.2.0` | 200 | 0 |
| `ffi_leak_tracker` | `0.1.2` | 200 | 0 |
| `file` | `7.0.1` | 200 | 0 |
| `flutter_secure_storage` | `11.2.0` | 200 | 0 |
| `flutter_secure_storage_darwin` | `0.4.3` | 200 | 0 |
| `flutter_secure_storage_linux` | `3.0.3` | 200 | 0 |
| `flutter_secure_storage_platform_interface` | `2.1.1` | 200 | 0 |
| `flutter_secure_storage_web` | `2.1.1` | 200 | 0 |
| `flutter_secure_storage_windows` | `4.2.2` | 200 | 0 |
| `frontend_server_client` | `4.2.0` | 200 | 0 |
| `glob` | `2.2.0` | 200 | 0 |
| `hooks` | `2.2.0` | 200 | 0 |
| `http_multi_server` | `3.2.3` | 200 | 0 |
| `http_parser` | `4.1.3` | 200 | 0 |
| `io` | `1.1.0` | 200 | 0 |
| `jni` | `1.3.0` | 200 | 0 |
| `jni_flutter` | `1.1.1` | 200 | 0 |
| `jni_util` | `1.0.1` | 200 | 0 |
| `js` | `0.7.2` | 200 | 0 |
| `listen` | `1.0.1` | 200 | 0 |
| `logging` | `1.3.0` | 200 | 0 |
| `matcher` | `0.12.17` | 200 | 0 |
| `material_color_utilities` | `0.13.0` | 200 | 0 |
| `meta` | `1.19.0` | 200 | 0 |
| `mime` | `2.1.0` | 200 | 0 |
| `native_toolchain_c` | `0.19.6` | 200 | 0 |
| `node_preamble` | `2.0.2` | 200 | 0 |
| `objective_c` | `9.6.4` | 200 | 0 |
| `package_config` | `2.2.0` | 200 | 0 |
| `path` | `1.9.1` | 200 | 0 |
| `path_provider` | `2.1.6` | 200 | 0 |
| `path_provider_android` | `2.3.1` | 200 | 0 |
| `path_provider_foundation` | `2.6.0` | 200 | 0 |
| `path_provider_linux` | `2.2.2` | 200 | 0 |
| `path_provider_platform_interface` | `2.1.3` | 200 | 0 |
| `path_provider_windows` | `2.3.0` | 200 | 0 |
| `platform` | `3.2.0` | 200 | 0 |
| `plugin_platform_interface` | `2.1.8` | 200 | 0 |
| `pool` | `1.5.3` | 200 | 0 |
| `process` | `5.0.6` | 200 | 0 |
| `pub_semver` | `2.2.1` | 200 | 0 |
| `record_use` | `1.1.1` | 200 | 0 |
| `shelf` | `1.4.3` | 200 | 0 |
| `shelf_packages_handler` | `3.0.3` | 200 | 0 |
| `shelf_static` | `1.2.1` | 200 | 0 |
| `shelf_web_socket` | `3.0.0` | 200 | 0 |
| `source_map_stack_trace` | `2.1.2` | 200 | 0 |
| `source_maps` | `0.10.14` | 200 | 0 |
| `source_span` | `1.10.2` | 200 | 0 |
| `sqlcipher_flutter_libs` | `0.7.0+eol` | 200 | 0 |
| `sqlite3` | `3.9.3` | 200 | 0 |
| `sqlite3_flutter_libs` | `0.6.0+eol` | 200 | 0 |
| `stack_trace` | `1.12.2` | 200 | 0 |
| `stream_channel` | `2.1.4` | 200 | 0 |
| `string_scanner` | `1.4.1` | 200 | 0 |
| `term_glyph` | `1.2.2` | 200 | 0 |
| `test` | `1.27.0` | 200 | 0 |
| `test_api` | `0.7.8` | 200 | 0 |
| `test_core` | `0.6.13` | 200 | 0 |
| `typed_data` | `1.4.0` | 200 | 0 |
| `vector_math` | `2.4.4` | 200 | 0 |
| `vm_service` | `15.4.0` | 200 | 0 |
| `watcher` | `1.2.1` | 200 | 0 |
| `web` | `1.1.2` | 200 | 0 |
| `web_socket` | `1.0.1` | 200 | 0 |
| `web_socket_channel` | `3.0.3` | 200 | 0 |
| `webkit_inspection_protocol` | `1.2.1` | 200 | 0 |
| `win32` | `6.4.0` | 200 | 0 |
| `xdg_directories` | `1.1.0` | 200 | 0 |
| `yaml` | `3.1.4` | 200 | 0 |

Raw per-package API responses, exact query timestamp, URLs, and feed update fields are in [`pub-advisory-feed.json`](pub-advisory-feed.json). No tests or builds were run.
