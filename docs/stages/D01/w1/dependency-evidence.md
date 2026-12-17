# D01/S01 dependency resolution evidence (W1)

S01 recorded the exact `test: 1.27.0` dev-only pin as pending owner approval. The owner accepted this exact pin in S02 authorization comment #7806299355; no unrelated dependency changes are authorized. Production dependencies remain only the approved D01 candidates actually needed by the workspace: `drift 2.36.0`, `drift_flutter 0.3.1`, and `flutter_secure_storage 11.2.0`; engine/source packages refer to local contracts. `test 1.27.0` is development-only for authored tests and test support.

## Commands and outcomes

| Command | Exit | Result |
|---|---:|---|
| `curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json -o /workspace/flutter-releases-linux.json` | 0 | Official stable manifest identified Flutter 3.50.3, revision `493b58a7f990b9f69491a0116208c713946ece77`, bundled Dart 3.14.3. |
| `sha256sum /workspace/sdk/flutter_linux_3.50.3-stable.tar.xz` | 0 | `2e33e549e2dc61593bad95296ca55da2bae072c2d84e9c010d80a982037364ce`, matched the official Linux x64 manifest. |
| `/workspace/sdk/flutter/bin/flutter --version` | 0 | Flutter 3.50.3 stable, framework revision `493b58a7f9`; Dart 3.14.3. |
| `/workspace/sdk/flutter/bin/dart --version` | 0 | Dart 3.14.3 stable, linux_x64. |
| `/workspace/sdk/flutter/bin/flutter pub get` (initial, test 1.27.2) | 1 | Failed: that exact version does not exist in pub registry. |
| `python3` Pub API version lookup (`https://pub.dev/api/packages/test`) | 0 | Verified available exact version `1.27.0` (latest at lookup: 1.34.0); substitution is proposed only, owner approval pending. |
| `/workspace/sdk/flutter/bin/flutter pub get` (test 1.27.0 candidate) | 0 | Resolved 85 hosted packages; created/updated workspace `pubspec.lock`. Repeated after adding the contract API test dependency and after pinning `flutter_secure_storage 11.2.0`; final exit 0. Flutter reported 8 packages have newer versions incompatible with current constraints. No app build or tests were run. |
| `/workspace/sdk/flutter/bin/dart pub deps --json > /workspace/work/w1_pub_deps.json` | 0 | Final graph inventory: 115 packages total, including workspace and SDK packages; 85 hosted packages listed below. |
| `/workspace/sdk/flutter/bin/dart format --output=none --set-exit-if-changed core/contracts/lib core/contracts/test core/testing/lib engines/connection_engine/lib engines/connection_engine/test packages/gateway_protocol/lib engines/*_engine/lib packages/design_system/lib` | 0 | 57 Dart files checked; no formatting changes required. |
| `/workspace/sdk/flutter/bin/dart analyze --fatal-infos core/contracts core/testing engines/connection_engine packages/gateway_protocol` | 0 | No issues found. Static analysis only. |
| `/workspace/sdk/flutter/bin/flutter analyze --no-pub --fatal-infos packages/design_system` | 0 | No issues found. Static analysis only. |
| `python3 tools/check_ownership.py --manifest docs/ownership/D01-S01.json --worker W1 --baseline ed42a7e5db68b19498000a089d485dfc092d46dd` | 0 | `OWNERSHIP OK worker=W1`, 88 paths. |
| `python3 /workspace/D01-S01-w1/tools/check_ownership.py --manifest /workspace/D01-S01-w1/docs/ownership/D01-S01.json --worker W2 --baseline ed42a7e5db68b19498000a089d485dfc092d46dd --range-base aa23cd6` (cwd `/workspace/D01-S01-w2`) | 0 | `OWNERSHIP OK worker=W2`, 5 paths. |
| `python3 /workspace/D01-S01-w1/tools/check_ownership.py --manifest /workspace/D01-S01-w1/docs/ownership/D01-S01.json --worker W3 --baseline ed42a7e5db68b19498000a089d485dfc092d46dd --range-base f5e13c0 --range-head 636138a` (cwd `/workspace/D01-S01-w3`) | 0 | `OWNERSHIP OK worker=W3`, 10 paths. |
| Same W3 guard command, with `--range-base d3e9b02 --range-head HEAD` | 0 | `OWNERSHIP OK worker=W3`, 10 paths. |

The lockfile records each resolved package version and hosted archive checksum. Full graph: [pubspec.lock](../../../../pubspec.lock). SDK metadata is pinned in [`tools/flutter_sdk.json`](../../../../tools/flutter_sdk.json).

The ownership guard requires `--baseline` to match the manifest and each `--range-base` to descend from that pinned main SHA. Optional `--range-head` bounds a commit interval. W3's worktree contains a shared W1 workspace cherry-pick (`d3e9b02`) between W3 source commits, so two ranges exclude those W1-only paths while covering W3's initial implementation and follow-up commits. These are static path checks, not tests.

## D01/S02 dependency and advisory delta

- Owner authorization comment #7806299355 accepts the resolved dev-only `test 1.27.0`; the lockfile remains the S01 resolved graph and no unrelated package was upgraded.
- The S02 preflight found no `osv-scanner`, `trivy`, or `grype` executable. The selected Cloud network policy is enforced and does not allow the OSV vulnerability database host. Pub.dev lockfile checksums/metadata establish package identity and resolution only, not known-vulnerability status. Advisory result: **NOT CHECKED**; no security clearance is claimed.
- .NET provider packages and Oracle distribution/platform review remain deferred to D02/D03 per the authorized S01 revision.

## License/notice inventory

Read the installed `LICENSE`/`NOTICE` file for each resolved hosted package and recorded its SHA256. The label is a simple text marker classification, not legal clearance. Every one of the 85 hosted dependencies has at least one local `LICENSE` file; multi-license notices and transitive native-code terms still need product distribution review.

| Package | Resolved | File | Text marker | File SHA256 |
|---|---:|---|---|---|
| `_fe_analyzer_shared` | `92.0.0` | LICENSE | BSD | `efa31b5ac790016736fa9761642b0af16d37cd4fb483de2905adb5258cb89722` |
| `analyzer` | `9.0.0` | LICENSE | BSD | `7e124af6a556f045cb3a20cafbdaa31602ac2c82cbcb3c3b15faaaf514b06028` |
| `args` | `2.7.0` | LICENSE | BSD | `dfb09c74e29386cd3e2719f32d4995d59526179753931d31840757c77fbf2791` |
| `async` | `2.13.1` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `boolean_selector` | `2.1.2` | LICENSE | BSD | `b71519245009a3b8f126196a5408ec031e216e8e0d985085958c6543f82a8a2a` |
| `characters` | `1.4.1` | LICENSE | BSD | `0371d1da6a57fb791db29d29b95333429205f51f3cb2eb3a0c12d91838a38744` |
| `cli_config` | `0.2.0` | LICENSE | BSD | `605bcf409f2347e3bcc9905ab70a2f3218e841bae372b0cbfbf305a222f74222` |
| `cli_util` | `0.6.2` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `code_assets` | `2.2.0` | LICENSE | BSD | `21ae23b0b9ff67a2dc75ab085d1e8db8ac548c5faf370af17f28dd2ef3b52b7b` |
| `collection` | `1.19.1` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `convert` | `3.1.2` | LICENSE | BSD | `ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888` |
| `coverage` | `1.16.2` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `crypto` | `3.0.8` | LICENSE | BSD | `ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888` |
| `drift` | `2.36.0` | LICENSE | MIT | `31f84e4edff98f0238a5bef1c2ce754e401fbab149782f0ff4dc9b68fd086f75` |
| `drift_flutter` | `0.3.1` | LICENSE | MIT | `7cf86321e740e4ff631ab6d00962c2d65fa85e4163bdd89334f1d22354ab0306` |
| `ffi` | `2.2.0` | LICENSE | BSD | `0371d1da6a57fb791db29d29b95333429205f51f3cb2eb3a0c12d91838a38744` |
| `ffi_leak_tracker` | `0.1.2` | LICENSE | BSD | `332f290333e64ed007b4f59aeeebd8fd3ceaadfbfa226a6cf2a3ab1583281624` |
| `file` | `7.0.1` | LICENSE | BSD | `f6df86b1412172537273e8e80ee2fb8a66aa7307ce0b39ea5ddab47ca41b8c49` |
| `flutter_secure_storage` | `11.2.0` | LICENSE | BSD | `55dafb084270616f95b9bea53654adda8bdcad95c022a83c4cf8769073f829fa` |
| `flutter_secure_storage_darwin` | `0.4.3` | LICENSE | BSD | `3754c516086c62307896512b68024837bee5d2bea42a55cfd03f7448b92b06c8` |
| `flutter_secure_storage_linux` | `3.0.3` | LICENSE | BSD | `55dafb084270616f95b9bea53654adda8bdcad95c022a83c4cf8769073f829fa` |
| `flutter_secure_storage_platform_interface` | `2.1.1` | LICENSE | BSD | `55dafb084270616f95b9bea53654adda8bdcad95c022a83c4cf8769073f829fa` |
| `flutter_secure_storage_web` | `2.1.1` | LICENSE | BSD | `55dafb084270616f95b9bea53654adda8bdcad95c022a83c4cf8769073f829fa` |
| `flutter_secure_storage_windows` | `4.2.2` | LICENSE | BSD | `55dafb084270616f95b9bea53654adda8bdcad95c022a83c4cf8769073f829fa` |
| `frontend_server_client` | `4.2.0` | LICENSE | BSD | `2cfa3ee8e7512e6d44c854b986510810fadc815f93f890373b3a81c1b6ccd256` |
| `glob` | `2.2.0` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `hooks` | `2.2.0` | LICENSE | BSD | `21ae23b0b9ff67a2dc75ab085d1e8db8ac548c5faf370af17f28dd2ef3b52b7b` |
| `http_multi_server` | `3.2.3` | LICENSE | BSD | `ff0b91d4f3c32b25cb6ec84985e8da89b0ba2a2b2f7eef353cda5e5423a20390` |
| `http_parser` | `4.1.3` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `io` | `1.1.0` | LICENSE | BSD | `ea97a7558a7bd7cee4e2355f7529e3cbebb0dcbb546ddb9a90f10c9eb6b08da5` |
| `jni` | `1.3.0` | LICENSE | BSD | `08a004aa8956c3cf3b24f7f69c966247233953e18e6afaa61191ea47b7eb70f6` |
| `jni_flutter` | `1.1.1` | LICENSE | BSD | `b1fcb475d67817411f335ac92872507011e574c4cb29cfdaaf7707b75641932c` |
| `jni_util` | `1.0.1` | LICENSE | BSD | `b1fcb475d67817411f335ac92872507011e574c4cb29cfdaaf7707b75641932c` |
| `js` | `0.7.2` | LICENSE | BSD | `efa4eaf6fdec22a36a61395ea70843db9ae815760bf663e068012c92b93c0184` |
| `listen` | `1.0.1` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `logging` | `1.3.0` | LICENSE | BSD | `dfb09c74e29386cd3e2719f32d4995d59526179753931d31840757c77fbf2791` |
| `matcher` | `0.12.17` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `material_color_utilities` | `0.13.0` | LICENSE | Apache-2.0 | `d103f246ef4c18dab8af0c1dcf6a8af884e5cff554da7261a48ac43c17d98f2e` |
| `meta` | `1.19.0` | LICENSE | BSD | `b71519245009a3b8f126196a5408ec031e216e8e0d985085958c6543f82a8a2a` |
| `mime` | `2.1.0` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `native_toolchain_c` | `0.19.6` | LICENSE | BSD | `aa81abb1ac43e40d2f5a606385edd37e974a5858d4109f7f439dd43d964487a7` |
| `node_preamble` | `2.0.2` | LICENSE | MIT, BSD | `41997ee02074e3796e539b81b4501ed7d8bc1a620d11ef32cf56494e778461a9` |
| `objective_c` | `9.6.4` | LICENSE | BSD | `1cda25a8de6880c5338de0b4a06ee89e8537c213eb1379c16a4c035bfd198b5c` |
| `package_config` | `2.2.0` | LICENSE | BSD | `0371d1da6a57fb791db29d29b95333429205f51f3cb2eb3a0c12d91838a38744` |
| `path` | `1.9.1` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `path_provider` | `2.1.6` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `path_provider_android` | `2.3.1` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `path_provider_foundation` | `2.6.0` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `path_provider_linux` | `2.2.2` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `path_provider_platform_interface` | `2.1.3` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `path_provider_windows` | `2.3.0` | LICENSE | BSD | `89519eca6f7b9529b35bdddd623a58c3af06a88c458dbd6531ddb4675acf75a9` |
| `platform` | `3.2.0` | LICENSE | BSD | `143839f62c9b7f88143ea9f688361c27050888acde7696b34e04414bd254fafc` |
| `plugin_platform_interface` | `2.1.8` | LICENSE | BSD | `89519eca6f7b9529b35bdddd623a58c3af06a88c458dbd6531ddb4675acf75a9` |
| `pool` | `1.5.3` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `process` | `5.0.6` | LICENSE | BSD | `5f018bbc25a55406d7a4e1d3229135439e315210b0050ca56dbb367a4934e85d` |
| `pub_semver` | `2.2.1` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `record_use` | `1.1.1` | LICENSE | BSD | `1cda25a8de6880c5338de0b4a06ee89e8537c213eb1379c16a4c035bfd198b5c` |
| `shelf` | `1.4.3` | LICENSE | BSD | `ff0b91d4f3c32b25cb6ec84985e8da89b0ba2a2b2f7eef353cda5e5423a20390` |
| `shelf_packages_handler` | `3.0.3` | LICENSE | BSD | `b71519245009a3b8f126196a5408ec031e216e8e0d985085958c6543f82a8a2a` |
| `shelf_static` | `1.2.1` | LICENSE | BSD | `ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888` |
| `shelf_web_socket` | `3.0.0` | LICENSE | BSD | `ff0b91d4f3c32b25cb6ec84985e8da89b0ba2a2b2f7eef353cda5e5423a20390` |
| `source_map_stack_trace` | `2.1.2` | LICENSE | BSD | `ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888` |
| `source_maps` | `0.10.14` | LICENSE | BSD | `ff0b91d4f3c32b25cb6ec84985e8da89b0ba2a2b2f7eef353cda5e5423a20390` |
| `source_span` | `1.10.2` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `sqlcipher_flutter_libs` | `0.7.0+eol` | LICENSE | Apache-2.0, MIT, BSD | `1052710c769806debc27128a04dd1819fffb0585828acb7816a3a1f485b6998a` |
| `sqlite3` | `3.9.3` | LICENSE | MIT | `67e5d73a3a0c6e41f33d688a672b1161bf7f16e04da9ae48a7a14f1ba7436a4d` |
| `sqlite3_flutter_libs` | `0.6.0+eol` | LICENSE | MIT | `67e5d73a3a0c6e41f33d688a672b1161bf7f16e04da9ae48a7a14f1ba7436a4d` |
| `stack_trace` | `1.12.2` | LICENSE | BSD | `ff0b91d4f3c32b25cb6ec84985e8da89b0ba2a2b2f7eef353cda5e5423a20390` |
| `stream_channel` | `2.1.4` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `string_scanner` | `1.4.1` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `term_glyph` | `1.2.2` | LICENSE | BSD | `ea97a7558a7bd7cee4e2355f7529e3cbebb0dcbb546ddb9a90f10c9eb6b08da5` |
| `test` | `1.27.0` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `test_api` | `0.7.8` | LICENSE | BSD | `ff1b9f0df9036c04be424b1e3ce12789bea880ad5ffc3a48e069ae2d40a087a4` |
| `test_core` | `0.6.13` | LICENSE | BSD | `ff1b9f0df9036c04be424b1e3ce12789bea880ad5ffc3a48e069ae2d40a087a4` |
| `typed_data` | `1.4.0` | LICENSE | BSD | `ff15faa32a2e638107b7789592b14426162a75ba620044ee2340a20ec6ce5e73` |
| `vector_math` | `2.4.4` | LICENSE | BSD | `420f7739f169097f0aad1242045169cd643c8f1d94e62866fad265ae4c369b7d` |
| `vm_service` | `15.4.0` | LICENSE | BSD | `ad6a71997da90924b2cfb1fb47ec46537f70faf469efe016168794ae45ed6888` |
| `watcher` | `1.2.1` | LICENSE | BSD | `3c32b53167c7dae9190c38dab5dd9fe1789c53623ebc7d1babcb29914c5b3f16` |
| `web` | `1.1.2` | LICENSE | BSD | `aa913ff50d7542eb8cc35b9f48a80928ac6819ba9057f85d424655e3e8dc271c` |
| `web_socket` | `1.0.1` | LICENSE | BSD | `cbe822ef3446af4366b2b82c48b0979d0b12865edfe74c22b9aa617fc362d6e0` |
| `web_socket_channel` | `3.0.3` | LICENSE | BSD | `a4b5d7d31626e90b77e8696f1c47643aa31f52e17c1907c1ab60b068110e6e10` |
| `webkit_inspection_protocol` | `1.2.1` | LICENSE | BSD | `eb9a6b9672316612439514f10b5d3b24bcd140313c96a73c370bb7b07897a8cd` |
| `win32` | `6.4.0` | LICENSE | BSD | `87ef8bccdd619f2345ba5b9026cf1d6cccb305e36ab83849a8a3af9293abde7e` |
| `xdg_directories` | `1.1.0` | LICENSE | BSD | `89519eca6f7b9529b35bdddd623a58c3af06a88c458dbd6531ddb4675acf75a9` |
| `yaml` | `3.1.4` | LICENSE | Unclassified from text (review required) | `d47b93335401b052d79a2f5a3710e4cf7b5aed782faedf84d40fbdd6eb934ec7` |

Flutter/Dart SDK and Flutter SDK packages are governed by their upstream SDK notices and are not included among these 85 hosted packages. Local workspace packages are project code. The workspace has no .NET/provider-host packages yet; Oracle redistribution checks remain deferred to D03 as authorized by the revised mission.

The resolved graph includes `sqlite3_flutter_libs 0.6.0+eol` and `sqlcipher_flutter_libs 0.7.0+eol` as transitive packages. Their `+eol` version suffixes are a maintenance concern to review before product distribution; no substitution was made because the approved candidate is drift_flutter 0.3.1 and the mission forbids silent dependency changes.

## Security advisory status

No vulnerability/advisory scanner was run. `flutter pub get` resolves versions and checksums but does not establish vulnerability clearance. Registry version availability was checked only for the missing test package version. Run a supported advisory audit before distribution and record its database/time/exit status; current result is **NOT CHECKED**.
