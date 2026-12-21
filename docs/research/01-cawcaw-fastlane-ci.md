# Research: `dbirks/cawcaw` Fastlane, Match, TestFlight, and XcodeGen CI/CD

Research date: **2026-12-21 (UTC)**.  
Target repository: `dbirks/local-ai-chat`.  
Scope: read-only inspection of `dbirks/cawcaw`, metadata-only inspection of the private `dbirks/ios-certificates` repository, and current GitHub/Apple/Fastlane documentation.

> **Security note:** no certificate, provisioning-profile, private-key, API-key, password, or other secret value was read or reproduced. Secret names below are names only. The certificate-repository listing was limited to paths, sizes, branch metadata, and its generated README/version file.

## 1. Executive recommendation

Do **not** copy `cawcaw`'s iOS project or workflow verbatim. It is a React/Capacitor app with a generated Capacitor Xcode project, an iOS 15 deployment target, CocoaPods, and a workflow pinned to Xcode 16.4. `local-ai-chat` is instead a native SwiftUI app for iOS 26+, with CloudKit sharing and per-device Keychain storage.

Recommended architecture:

1. **`ci.yml`**: pull requests and pushes to `main`; no Apple credentials. Generate the project with XcodeGen, build with a pinned Xcode, run unit tests and XCUITest screenshot tests, and upload `.xcresult` files and PNGs as artifacts.
2. **`testflight.yml`**: tags, explicit manual dispatch, and a `workflow_run` after successful CI on `main`. Use a GitHub Environment, serialized releases, Match in read-only mode by default, and upload-only builds for routine `main` runs. External distribution requires an explicit manual choice and Apple review where applicable.
3. **Project generation**: use **XcodeGen `project.yml` + a local SwiftPM package** for business logic. Do not use Tuist for this small app and do not use SwiftPM alone to generate the iOS app target, schemes, resources, entitlements, and test targets.
4. **Signing**: App Store Connect API key + Fastlane Match against the existing private certificates repository. Use the repository's actual `master` branch, not Match's default `main` branch.
5. **Runner**: use `macos-26` with Xcode **26.6** for ordinary CI, and `xcode-27` with stable Xcode **27.1** for a current-SDK release job (with `macos-26`/26.6 as a verified fallback). Pin exact versions; never use an unqualified `latest` when a release candidate is installed.

The proposed identifiers in the examples are **`com.davidbirks.localaichat`** and **`iCloud.com.davidbirks.localaichat`**. They are working assumptions, not confirmed portal state. The design handoff explicitly leaves the final app name and icon open; “Local AI Chat” is only the working display name.

## 2. What was inspected

### 2.1 `dbirks/cawcaw`

Inspected a read-only clone at `/tmp/cawcaw-inspect`, revision:

```text
8f26f22cb6fda27e538f1419e133fcb624629702
2026-03-25T22:23:24Z chore: Resolve .gitignore merge conflict from stash pop
```

The clone was removed after the research was written. Important files inspected:

- `.github/workflows/build.yaml`, `claude.yml`, `e2e.yaml.hold`, and `release-please.yaml`.
- `ios/fastlane/Fastfile`, `ios/fastlane/Matchfile`, `ios/Gemfile`, and `ios/Gemfile.lock`.
- `ios/App/App.xcodeproj/project.pbxproj`, `ios/App/App/Info.plist`, `PrivacyInfo.xcprivacy`, `AppDelegate.swift`, and `Podfile`.
- `capacitor.config.ts`, `package.json`, `README.md`, `iOS-DEPLOYMENT.md`, `IOS_DIRECT_INSTALL.md`, `scripts/setup-ios-deployment.sh`, `.env.example`, and the CI section of `docs/initial-requirements.md`.

There is no `Appfile`, `Pluginfile`, `Gymfile`, `project.yml`, `Package.swift`, `.entitlements` file, `.xcscheme`, or remote/local SwiftPM package in that revision.

### 2.2 `dbirks/ios-certificates` metadata only

GitHub API metadata reported:

```text
private: true
default branch: master
branches: master
```

The recursive tree contains this standard Match-shaped layout (tree entries were metadata only; the generated README/version text was read separately):

```text
README.md
match_version.txt
certs/distribution/Q7T8LZTKQ2.cer
certs/distribution/Q7T8LZTKQ2.p12
profiles/appstore/AppStore_app.cawcaw.mobileprovision
profiles/appstore/AppStore_dev.birks.snakegame_tvos.mobileprovision
```

The second profile is for a different tvOS bundle. `match_version.txt` contains `2.232.2`; this is version metadata, not a credential. The README says the files are OpenSSL-encrypted and contain certificates/private keys.

**Consequence:** the layout is recognizably Fastlane Match, but the current contents do not provide a development profile, an ad-hoc profile, or a profile for `local-ai-chat`. A first Match sync for the new bundle ID must be bootstrapped deliberately; normal CI should then be read-only.

## 3. Exact `cawcaw` findings

### 3.1 Workflow inventory and behavior

| File | State | Relevant behavior |
|---|---|---|
| `.github/workflows/build.yaml` | Active | Named `iOS TestFlight Deployment`; pushes to `main`/`develop`, `v*` tags, and manual dispatch. Runs on `macos-15`, checks out with `fetch-depth: 0`, builds the React app, syncs Capacitor, installs Pods, selects Xcode 16.4, runs Match, builds, and uploads. |
| `.github/workflows/claude.yml` | Active | Ubuntu Claude Code integration; uses `CLAUDE_CODE_OAUTH_TOKEN`. |
| `.github/workflows/e2e.yaml.hold` | **Not active** | The `.hold` suffix means GitHub does not load it as a workflow. It contains Playwright setup and three test secrets. |
| `.github/workflows/release-please.yaml` | Active | Ubuntu release-please; uses `RELEASE_PLEASE_TOKEN` and has write permissions for contents and pull requests. |

The active iOS workflow's important structure is:

```yaml
on:
  push:
    branches: [main, develop]
    tags: ['v*']
  workflow_dispatch:
    inputs:
      environment: {options: [testflight, development]}
      force_write: {type: boolean, default: false}

jobs:
  build-and-deploy:
    runs-on: macos-15
    steps:
      - uses: actions/checkout@v5
        with: {fetch-depth: 0}
      - run: BUILD_NUMBER=$(date +%Y%m%d%H%M%S)
      - uses: ruby/setup-ruby@v1
        with: {ruby-version: '3.2', bundler-cache: true, working-directory: ios}
      - run: sudo xcode-select -s /Applications/Xcode_16.4.app
      - run: pnpm cap:sync:ios
      - run: cd ios/App && pod install --repo-update
      - run: bundle exec fastlane certificates_distribution
      - run: bundle exec fastlane beta
```

Notable discrepancies:

- The manual `environment` input is never read; both choices still run the same `beta` lane.
- The workflow generates a seconds-resolution `BUILD_NUMBER`, but only passes it to the React build. `Fastfile` independently uses `Time.now.strftime("%Y%m%d%H%M")` (minutes), so the workflow summary and uploaded build number can differ.
- Pushes to `main` and `develop` deploy, as do `v*` tags. There is no separate PR-only CI workflow for iOS.
- The workflow claims tag builds become external TestFlight releases, but external distribution still depends on App Store Connect processing and, for external testing, Apple's review/tester setup. It is not an instantaneous “external testers are notified” guarantee.
- There is no `actions/cache` step. The only dependency cache is `ruby/setup-ruby`'s `bundler-cache: true`; Pods are updated with `pod install --repo-update` on every run.

### 3.2 Fastfile, Matchfile, Gemfile, and signing

`ios/fastlane/Fastfile` defines these lanes:

```ruby
private_lane :load_asc_api_key do
  app_store_connect_api_key(
    key_id: ENV["ASC_KEY_ID"],
    issuer_id: ENV["ASC_ISSUER_ID"],
    key_content: ENV["ASC_PRIVATE_KEY"],
    duration: 1200,
    in_house: false
  )
end

lane :sync_certificates do
  match(type: "appstore", readonly: ENV["CI"] && ...,
        keychain_name: ENV["CI"] ? "build.keychain" : "login.keychain")
end

lane :build_release do
  build_number = Time.now.strftime("%Y%m%d%H%M")
  increment_build_number(build_number: build_number,
                         xcodeproj: "App/App.xcodeproj")
  build_app(scheme: "App", workspace: "App/App.xcworkspace",
            export_method: "app-store", ...)
end

lane :upload_testflight do
  upload_to_testflight(
    ipa: "./App.ipa",
    skip_submission: !is_external_release,
    distribute_external: is_external_release,
    groups: is_external_release ? ["Pre-release"] : nil
  )
end

lane :beta do
  build_release
  upload_testflight
end
```

The actual file also has development/ad-hoc lanes, icon generation, manual `xcargs`, and an error handler. Key details:

- Match uses `type: "appstore"` for TestFlight and `type: "development"`/`"adhoc"` for other lanes.
- CI Match is read-only unless `MATCH_FORCE_WRITE` is the string `true`.
- `build_app` uses `App/App.xcworkspace`, `export_method: "app-store"`, manual signing, `PROVISIONING_PROFILE_SPECIFIER='match AppStore app.cawcaw'`, and an export-options profile mapping for `app.cawcaw`.
- `upload_to_testflight` uses `skip_waiting_for_build_processing: false`; tag detection is based on `GITHUB_REF` beginning with `refs/tags/v`.
- `ITSAppUsesNonExemptEncryption` is `false` in `Info.plist`; there is no Fastlane export-compliance option in the lane.
- `ios/Gemfile` pins Fastlane **2.228.0**, CocoaPods, `abbrev`, and `fastlane-plugin-appicon`; the lockfile agrees on Fastlane 2.228.0. The certificates repository's `match_version.txt` says 2.232.2, and the current public Fastlane release is newer (see below).
- `Matchfile` uses `git_url(ENV["MATCH_GIT_URL"])`, `storage_mode("git")`, `type("development")` as its default, and `app_identifier(["app.cawcaw"])`.

The Xcode project has one app target and no test targets. It uses `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, `MARKETING_VERSION = 0.1`, `CURRENT_PROJECT_VERSION = 1`, manual signing, and the `app.cawcaw` Match profile. `Info.plist` also contains a microphone usage description and a custom URL scheme. There are no CloudKit, Push, or Keychain entitlements.

### 3.3 Every GitHub Actions secret reference found (names only)

#### Actively referenced by workflow files

| Secret name | File | Purpose |
|---|---|---|
| `ASC_KEY_ID` | `build.yaml` | App Store Connect API key ID. |
| `ASC_ISSUER_ID` | `build.yaml` | App Store Connect issuer ID. |
| `ASC_PRIVATE_KEY` | `build.yaml` | App Store Connect `.p8` private key content. |
| `FASTLANE_MATCH_DEPLOY_KEY` | `build.yaml` | SSH private key used to clone the Match repository. |
| `FASTLANE_MATCH_GIT_URL` | `build.yaml` | Match Git repository URL. |
| `FASTLANE_MATCH_PASSWORD` | `build.yaml` | Password used to decrypt/encrypt Match artifacts. |
| `VITE_SENTRY_DSN` | `build.yaml` | Sentry DSN supplied to the React build. |
| `CLAUDE_CODE_OAUTH_TOKEN` | `claude.yml` | Claude Code authentication. |
| `RELEASE_PLEASE_TOKEN` | `release-please.yaml` | Release-please GitHub token. |

#### Present in the inactive `.hold` workflow

| Secret name | Purpose |
|---|---|
| `TEST_OPENAI_API_KEY` | Playwright test API key. |
| `TEST_HF_USERNAME` | Hugging Face test username. |
| `TEST_HF_PASSWORD` | Hugging Face test password. |

#### Documented/proposed only; not consumed by the active workflows

These appear in `iOS-DEPLOYMENT.md`, `scripts/setup-ios-deployment.sh`, or the documentary CI example in `docs/initial-requirements.md`:

```text
APPLE_CERTIFICATE_BASE64
BUILD_CERTIFICATE_BASE64
P12_PASSWORD
BUILD_PROVISION_PROFILE_BASE64
KEYCHAIN_PASSWORD
APPLE_ID
APP_SPECIFIC_PASSWORD
MATCH_PASSWORD
MATCH_GIT_BASIC_AUTHORIZATION
MATCH_GIT_URL
```

`APPLE_CERTIFICATE_BASE64` and `BUILD_CERTIFICATE_BASE64` are inconsistent names in the documentary example; neither should be copied into the new pipeline. The active workflow instead uses the `FASTLANE_MATCH_*` names above and maps them to `MATCH_PASSWORD`/`MATCH_GIT_URL` environment variables.

### 3.4 CI/CD environment variables found (names and purposes only)

| Variable | Where / purpose |
|---|---|
| `NODE_VERSION`, `RUBY_VERSION`, `TZ` | Workflow toolchain and timestamp timezone settings. |
| `BUILD_NUMBER` | Seconds timestamp passed to the React build; not the Fastlane build number. |
| `VITE_SENTRY_DSN` | Secret mapped into the React build environment. |
| `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY` | API-key fields consumed by Fastlane. |
| `MATCH_PASSWORD`, `MATCH_GIT_URL`, `MATCH_FORCE_WRITE` | Match decryption, repository location, and explicit write/force behavior. |
| `GIT_SSH_COMMAND` | SSH command used for Match's Git clone. |
| `GITHUB_REF`, `GITHUB_REF_NAME` | Automatic GitHub ref values used to detect tag releases. |
| `CI` | Automatic CI flag; Fastfile uses it for `setup_ci` and Match read-only behavior. |
| `GITHUB_OUTPUT`, `GITHUB_ENV`, `GITHUB_STEP_SUMMARY` | Automatic GitHub workflow files used for outputs, environment, and summaries. |
| `DEV_SERVER_PID` | Inactive E2E workflow's background-server cleanup. |
| `TEST_OPENAI_API_KEY`, `TEST_HF_USERNAME`, `TEST_HF_PASSWORD` | Inactive E2E test credentials. |
| `TEST_HF_MCP_URL`, `TEST_BASE_URL` | Inactive E2E test endpoints. |
| `NODE_ENV`, `MODE`, `npm_package_version` | Capacitor/Vite Sentry environment and release naming (`import.meta.env.MODE` is also used). |
| `PLAYWRIGHT_REUSE_SERVER` | Playwright development-script setting. |
| `SENTRY_AUTH_TOKEN`, `SENTRY_ORG`, `SENTRY_PROJECT` | `.env.example` Sentry configuration names. |
| `TEST_HEADLESS`, `TEST_TIMEOUT` | `.env.example` Playwright configuration names. |
| `MATCH_GIT_BASIC_AUTHORIZATION` | Documented alternative HTTPS authentication; not active in `cawcaw`. |

`CODE_SIGN_IDENTITY`, `CODE_SIGN_STYLE`, `PROVISIONING_PROFILE_SPECIFIER`, and `OTHER_CODE_SIGN_FLAGS` appear in Fastfile `xcargs`; they are Xcode build settings/arguments, not additional GitHub environment variables. Workflow expressions also use the GitHub contexts `github.event.inputs.force_write`, `github.event.inputs.environment`, `github.event_name`, `github.repository`, `github.run_id`, `github.server_url`, and `github.sha`; these are contexts rather than shell environment variables. The inactive E2E workflow also prints a prefix of a test API key and a test username; that logging pattern should not be copied.

## 4. Current late-2026 runners and tool versions

### 4.1 Official GitHub runner manifests

The official runner-images README's label table says `macos-latest` and `macos-26` are ARM64 macOS 26 labels; `macos-15` is now an ARM64 label, while the `-intel`/`-large` labels are x64. The dedicated `xcode-27` label is ARM64. Manifest filenames such as `macos-26-arm64-Readme.md` should not be confused with YAML labels.

| YAML label(s) | Architecture / current image | Xcode and SDK facts from the official manifest |
|---|---|---|
| `macos-latest`, `macos-26`, `macos-26-xlarge` | ARM64; macOS 26.7.3, image `20261215.0952.1` | Default **Xcode 26.6**; also 26.5, 26.4.1, 26.3, 26.2, 26.1.1, 26.0.1. iOS 26.0, 26.1, 26.2, 26.4, 26.5 SDKs; listed iOS simulators are 26.2, 26.4, and 26.5. |
| `macos-26-intel`, `macos-26-large` | x64 macOS 26 labels | Use the corresponding x64 manifest before selecting a destination; do not assume the ARM64 image's exact package list. |
| `macos-15`, `macos-15-xlarge` | ARM64; macOS 15.8.3, image `20261215.0925.1` | Default **Xcode 16.4**; also 16.0–16.3 and 26.0.1, 26.1.1, 26.2, 26.3. iOS 26.0, 26.1, 26.2 SDKs and simulators; no 26.4/26.5 in that manifest. |
| `macos-15-intel`, `macos-15-large` | x64 macOS 15 labels | Use the corresponding manifest for an x64-only dependency. |
| `xcode-27`, `xcode-27-xlarge` | ARM64; macOS 27.0.1, image `20261216.0451` | Default **Xcode 27.1**; also 27.0, 27.2, and **27.3 Release Candidate**. iOS 27.0–27.3 SDKs and simulators. |

Sources: [runner label table](https://github.com/actions/runner-images/blob/main/README.md), [macOS 26 manifest](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md), [macOS 15 manifest](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md), and [Xcode 27 manifest](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md).

**Practical choice:** `macos-15` still defaulting to Xcode 16.4 explains why `cawcaw` must explicitly select it. It is not a good default for an iOS 26 SwiftUI project. `macos-latest` is a moving label; pin the OS label and Xcode. For current iOS 27 SDK validation, `xcode-27` is the dedicated label, but pin **27.1** (or another verified stable release), not `latest` and not the installed 27.3 RC.

### 4.2 Latest release tags checked through `gh api repos/<owner>/<repo>/releases/latest`

| Project | Latest tag at research time | Published |
|---|---|---|
| `actions/checkout` | `v7.0.1` | 2026-07-20 |
| `ruby/setup-ruby` | `v1.349.0` | 2026-12-08 |
| `maxim-lobanov/setup-xcode` | `v1.7.0` | 2026-03-18 |
| `fastlane/fastlane` | `2.243.0` | 2026-12-11 |
| `yonaskolb/XcodeGen` | `2.49.1` | 2026-12-10 |
| `XcodesOrg/xcodes` | `2.2.1` | 2026-11-24 |
| `actions/upload-artifact` | `v7.0.2` | 2026-10-07 |
| `actions/download-artifact` | `v8.0.2` | 2026-10-07 |
| `actions/cache` | `v6.1.0` | 2026-06-26 |
| `actions/setup-node` | `v7.2.0` | 2026-12-02 |
| `pnpm/action-setup` | `v6.1.1` | 2026-11-03 |
| `googleapis/release-please-action` | `v5.0.4` | 2026-12-18 |

`maxim-lobanov/setup-xcode` switches among Xcode versions already installed on GitHub-hosted images. `XcodesOrg/xcodes` can download/install Xcode when one is not preinstalled, but it needs additional authentication/privileges and is unnecessary for the recommended images. The old `robots-and-pencils/xcodes` repository path returns 404; use `XcodesOrg/xcodes`.

## 5. Recommended CI/CD architecture

### 5.1 `ci.yml`: PR and `main` verification, never deployment

```yaml
name: CI
on:
  pull_request:
  push:
    branches: [main]
permissions:
  contents: read
jobs:
  linux-static:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      # Run the repository's existing Python/YAML/SwiftPM-portable checks here.
  ios-build-test:
    runs-on: macos-26
    timeout-minutes: 45
    steps:
      - uses: actions/checkout@v7
      - uses: maxim-lobanov/setup-xcode@v1
        with:
          xcode-version: '26.6'
      - run: |
          brew install mint
          mint install yonaskolb/XcodeGen@2.49.1
          ~/.mint/bin/xcodegen --version
          ~/.mint/bin/xcodegen generate
          xcodebuild -list -project LocalAIChat.xcodeproj
      - run: mkdir -p test-results screenshots
      - run: |
          xcodebuild test \
            -project LocalAIChat.xcodeproj -scheme LocalAIChat \
            -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
            -only-testing:LocalAIChatTests \
            -resultBundlePath test-results/unit.xcresult
      - run: |
          xcodebuild test \
            -project LocalAIChat.xcodeproj -scheme LocalAIChat \
            -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
            -only-testing:LocalAIChatUITests \
            -disableConcurrentTesting \
            -resultBundlePath test-results/ui.xcresult
      - uses: actions/upload-artifact@v7
        if: always()
        with:
          name: ios-screenshots-${{ github.run_id }}
          path: |
            screenshots/**/*.png
            test-results/**/*.xcresult
          if-no-files-found: warn
          retention-days: 14
```

The Linux job should use the repository's existing tools (`python3`, `pytest`, `node --check`, etc.); no Node/pnpm/CocoaPods setup is needed for the pure SwiftUI app. The macOS job must be the gate for merging. Do not put Apple secrets in this workflow or use `pull_request_target` with secrets.

### 5.2 `testflight.yml`: gated release path

Recommended triggers:

```yaml
on:
  push:
    tags: ['v*']
  workflow_dispatch:
    inputs:
      version:
        description: 'Marketing version, for example 1.2.3 (without v)'
        required: true
        type: string
      distribute_external:
        description: 'Submit/distribute to the configured external TestFlight group'
        required: false
        default: false
        type: boolean
      force_match_write:
        description: 'One-time Match bootstrap only; never enable for routine builds'
        required: false
        default: false
        type: boolean
  workflow_run:
    workflows: ['CI']
    branches: [main]
    types: [completed]
```

This gives `main` a deployment path **only after CI succeeds**, rather than racing a release against the CI job. For a `workflow_run`, check out `github.event.workflow_run.head_sha`, never a pull-request head. For tags/manual dispatch, check out `github.sha`. Use a `testflight` GitHub Environment with scoped secrets. If that environment requires an approver, routine `main` uploads will also pause; use a separate approval rule/environment for manual/external releases if unattended internal uploads are desired.

Use a non-cancelling concurrency group so two release jobs cannot choose the same build number:

```yaml
concurrency:
  group: testflight-${{ github.repository }}
  cancel-in-progress: false
```

The release job should have this condition and runner:

```yaml
jobs:
  testflight:
    if: >-
      github.event_name == 'workflow_dispatch' ||
      startsWith(github.ref, 'refs/tags/') ||
      (github.event_name == 'workflow_run' &&
       github.event.workflow_run.conclusion == 'success')
    runs-on: xcode-27 # verified fallback: macos-26 + Xcode 26.6
    environment: testflight
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ github.event_name == 'workflow_run' && github.event.workflow_run.head_sha || github.sha }}
          fetch-depth: 0
      - uses: maxim-lobanov/setup-xcode@v1
        with:
          xcode-version: '27.1'
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: '3.4'
          bundler-cache: true
      - id: version
        env:
          INPUT_VERSION: ${{ inputs.version || vars.MARKETING_VERSION }}
        run: |
          if [[ "$GITHUB_REF" == refs/tags/v* ]]; then
            version="${GITHUB_REF_NAME#v}"
          else
            version="${INPUT_VERSION:-1.0.0}"
          fi
          [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
          echo "MARKETING_VERSION=$version" >> "$GITHUB_OUTPUT"
      # Pin XcodeGen to the reviewed release (2.49.1 at research time).
      - run: |
          brew install mint
          mint install yonaskolb/XcodeGen@2.49.1
          ~/.mint/bin/xcodegen --version
          ~/.mint/bin/xcodegen generate
      # Create build.keychain and configure Match SSH here; see §10.
      - run: bundle exec fastlane testflight
        env:
          ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
          ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
          ASC_PRIVATE_KEY: ${{ secrets.ASC_PRIVATE_KEY }}
          MATCH_PASSWORD: ${{ secrets.MATCH_PASSWORD }}
          MATCH_GIT_URL: ${{ vars.MATCH_GIT_URL }}
          MATCH_GIT_BRANCH: ${{ vars.MATCH_GIT_BRANCH }}
          MATCH_FORCE_WRITE: ${{ inputs.force_match_write }}
          APPLE_TEAM_ID: ${{ vars.APPLE_TEAM_ID }}
          MARKETING_VERSION: ${{ steps.version.outputs.MARKETING_VERSION }}
          DISTRIBUTE_EXTERNAL: ${{ inputs.distribute_external }}
          TESTFLIGHT_GROUP: ${{ vars.TESTFLIGHT_GROUP }}
          USES_NON_EXEMPT_ENCRYPTION: ${{ vars.USES_NON_EXEMPT_ENCRYPTION }}
```

The `version` step validates the tag/input as `X.Y.Z`, strips a leading `v`, and writes `MARKETING_VERSION` to `$GITHUB_OUTPUT`. For routine `main` runs, set the `MARKETING_VERSION` repository/environment variable to the current approved version; the `1.0.0` shell fallback is only for the initial bootstrap. Routine `main` and tag runs are **upload only** (`skip_submission: true`); external distribution is a manual-dispatch choice and requires `TESTFLIGHT_GROUP`, beta information, and Apple review where required.

### 5.3 Cache and artifact policy

- Use `ruby/setup-ruby` with `bundler-cache: true`; commit `Gemfile.lock`. The workflow examples use `mint install yonaskolb/XcodeGen@2.49.1` and invoke `~/.mint/bin/xcodegen` explicitly so the version and executable path are deterministic. A plain `brew install xcodegen` is only a bootstrap alternative; assert its version before using it for a release.
- Do not cache `DerivedData` by default. A stale generated project or SwiftPM graph is more dangerous than a slower build. If it is later needed, key the cache by `project.yml`, all included specs, `Package.resolved`, and the selected Xcode version, and regenerate the project on every run.
- XcodeGen can use `--use-cache` for its spec hash, but correctness still comes from regenerating after checkout.
- Upload `.xcresult` bundles and screenshots with `actions/upload-artifact@v7`; use `if: always()` so failed UI runs remain inspectable. A Linux operator can retrieve them with `gh run download <run-id> -n ios-screenshots-<run-id> -D /tmp/ios-artifacts`.
- Pin actions to reviewed full commit SHAs for supply-chain hardening. The tags below are readable starting points, not a substitute for SHA pinning.

## 6. XcodeGen versus Tuist versus SwiftPM-only

**Recommendation: XcodeGen for the app project, SwiftPM for portable logic.** XcodeGen 2.49.1 explicitly supports generation on CI, Git-friendly specs, automatic source synchronization, schemes, entitlements, and SwiftPM package references. It avoids `.pbxproj` merge conflicts when all editing happens on Linux.

- **Tuist** is reasonable for a large multi-module workspace with many teams, but it adds a second project-authoring system and plugin/configuration surface for this app. It is not necessary for one SwiftUI app plus two test targets.
- **SwiftPM-only** is good for `Packages/LocalAIChatCore` and Linux-runnable logic tests, but it does not replace an iOS application target with SwiftUI resources, an `.xcodeproj`, shared schemes, entitlements, and XCUITest targets.
- Keep the generated `LocalAIChat.xcodeproj` out of Git. Generate it in every CI job with `xcodegen generate`; make `project.yml` the only project-authoring edit point.
- Use the stable `pbxproj` format initially. XcodeGen 2.49.1 documents an experimental `xcproj`/`projectFormat: xcode27_0` path for Xcode 27.2+, but Fastlane/gym compatibility and tooling maturity favor `pbxproj` for the first pipeline.
- Pin remote SwiftPM dependencies with reviewed `exactVersion`/`revision` values or a deliberately committed lockfile. Because the generated workspace may be ignored with the `.xcodeproj`, do not rely on an untracked, automatically changing `Package.resolved` for reproducible releases.

## 7. Starter `project.yml`

This is a blueprint for the planned tree in `docs/research/07-swift-architecture-testing.md`; create the referenced source/resource/test directories before running it. The bundle ID/container and export-compliance value are explicit confirmation items.

```yaml
name: LocalAIChat
options:
  projectFormat: pbxproj
  bundleIdPrefix: com.davidbirks
  deploymentTarget:
    iOS: "26.0"
  createIntermediateGroups: true

settings:
  base:
    SWIFT_VERSION: "6.0"
    SWIFT_STRICT_CONCURRENCY: complete
    ENABLE_USER_SCRIPT_SANDBOXING: YES
    CODE_SIGN_STYLE: Automatic
    MARKETING_VERSION: "1.0.0"
    CURRENT_PROJECT_VERSION: "1"
  configs:
    Release:
      CODE_SIGN_STYLE: Manual

packages:
  LocalAIChatCore:
    path: Packages/LocalAIChatCore
  # Example only; pin and review before adding a remote dependency:
  # SwiftSnapshotTesting:
  #   url: https://github.com/pointfreeco/swift-snapshot-testing
  #   from: "1.19.7"

targets:
  LocalAIChat:
    type: application
    platform: iOS
    deploymentTarget: "26.0"
    sources:
      - path: App/Sources
      - path: App/Resources
    dependencies:
      - package: LocalAIChatCore
        product: LAFeatureState
      - package: LocalAIChatCore
        product: LACModels
    info:
      path: App/Info.plist
      properties:
        CFBundleDisplayName: Local AI Chat
        CFBundleShortVersionString: "$(MARKETING_VERSION)"
        CFBundleVersion: "$(CURRENT_PROJECT_VERSION)"
        # TODO(David): confirm export compliance before shipping this value.
        ITSAppUsesNonExemptEncryption: false
        NSMicrophoneUsageDescription: "Local AI Chat uses the microphone for dictation and live voice."
        NSPhotoLibraryUsageDescription: "Local AI Chat lets you choose photos and images for chats."
    entitlements:
      path: App/LocalAIChat.entitlements
      properties:
        com.apple.developer.cloudkit-services:
          - development
          - production
        com.apple.developer.cloudkit.container-identifier: iCloud.com.davidbirks.localaichat
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.davidbirks.localaichat
        TARGETED_DEVICE_FAMILY: "1,2"
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        INFOPLIST_KEY_UILaunchScreen_Generation: YES

  LocalAIChatTests:
    type: bundle.unit-test
    platform: iOS
    deploymentTarget: "26.0"
    sources: [App/Tests]
    dependencies:
      - target: LocalAIChat

  LocalAIChatUITests:
    type: bundle.ui-testing
    platform: iOS
    deploymentTarget: "26.0"
    sources: [App/UITests]
    dependencies:
      - target: LocalAIChat

schemes:
  LocalAIChat:
    build:
      targets:
        LocalAIChat: all
        LocalAIChatTests: [test]
        LocalAIChatUITests: [test]
    run:
      config: Debug
    test:
      config: Debug
      gatherCoverageData: true
      targets:
        - LocalAIChatTests
        - LocalAIChatUITests
```

Validate with `xcodegen dump`, `xcodegen generate`, and `xcodebuild -list -project LocalAIChat.xcodeproj`. Confirm that the scheme is shared and that both test targets appear. If strict concurrency produces a large initial migration, temporarily use `minimal` and tighten it in reviewed increments; do not hide errors with `@preconcurrency` imports.

## 8. Entitlements, capabilities, export compliance, and icons

### 8.1 CloudKit

The starter declares both CloudKit services and the container identifier:

```yaml
entitlements:
  path: App/LocalAIChat.entitlements
  properties:
    com.apple.developer.cloudkit-services: [development, production]
    com.apple.developer.cloudkit.container-identifier: iCloud.com.davidbirks.localaichat
```

The App ID must have the iCloud/CloudKit capability and the same container must be associated with that App ID. Match must generate a profile containing those entitlements. A project entitlement alone does not grant the capability; a profile without it commonly causes a codesigning error, while a container-name mismatch causes runtime CloudKit failures. The design handoff's zone-wide sharing also requires a custom record zone with zone-wide sharing capability and a `CKShare(recordZoneID:)`; it is not enough to enable the checkbox.

### 8.2 Push notifications — only if actually used

Do not add push merely because it appears in an old project template. If push is required, use configuration-specific entitlement files so Debug and Release match their profiles:

```yaml
# App/LocalAIChat.Debug.entitlements
aps-environment: development
# plus the same CloudKit properties as the release file

# App/LocalAIChat.Release.entitlements
aps-environment: production
# plus the same CloudKit properties as the debug file
```

Then select the files with target settings rather than one unconditional `aps-environment`:

```yaml
settings:
  configs:
    Debug:
      CODE_SIGN_ENTITLEMENTS: App/LocalAIChat.Debug.entitlements
    Release:
      CODE_SIGN_ENTITLEMENTS: App/LocalAIChat.Release.entitlements
```

Apple documents `aps-environment` as `development` or `production` and says Xcode normally derives it from the provisioning profile. Enable Push Notifications in the App ID/profile as well. If push is not a requirement, omit both the entitlement and `UIBackgroundModes: remote-notification`.

### 8.3 Keychain: storage is not sharing

The handoff requires API keys and custom header values to remain in the Keychain **on each device**. Reading/writing the app's own Keychain items does **not** require `keychain-access-groups`. Do not add that entitlement just to use Keychain.

Add Keychain Sharing only when another app or an app group must share items:

```yaml
keychain-access-groups:
  - "$(AppIdentifierPrefix)com.davidbirks.localaichat"
# For an app group, also declare com.apple.security.application-groups
# and use the matching group identifier in both places.
```

Apple defines `keychain-access-groups` as the identifiers of Keychain groups the app may share items with and says to enable Keychain Sharing in Xcode. iCloud Keychain sync/associated-domain requirements are a separate design decision; do not infer them from ordinary Keychain storage. Test the exact chosen approach on two real Apple IDs.

### 8.4 Export compliance

`ITSAppUsesNonExemptEncryption` tells App Store Connect whether the app, including linked libraries, uses non-exempt encryption. If absent, App Store Connect asks the questionnaire during submission; if `YES`, an export-compliance code is typically needed. The starter's `false` is a **placeholder requiring David's review**, especially because the design includes self-signed-certificate trust and TLS pinning. Confirm the answer with the actual networking/dependency stack and keep the Info.plist value and Fastlane `uses_non_exempt_encryption` option consistent. Also complete the App Store Connect privacy questionnaire and maintain `PrivacyInfo.xcprivacy`; the handoff's no-analytics rule does not eliminate Apple's privacy declarations.

### 8.5 App Icon Composer versus `AppIcon.appiconset`

Apple's current documentation supports two approaches:

- **Icon Composer:** a single multilayer icon file, normally named `AppIcon.icon`, added to the target. The target's App Icon name must match the filename without its extension. It supports Default, Dark, and Mono (clear/tinted) appearances and replaces an existing app-icon asset catalog in the latest Xcode. The standalone Icon Composer requires macOS Tahoe 26.4 or later.
- **Asset catalog:** `AppIcon.appiconset` inside `Assets.xcassets`. iOS/iPadOS can auto-generate variations from one 1024×1024 image; dark and tinted variations can be supplied explicitly. The dark icon should have a transparent background and the tinted icon should be grayscale.

For a Linux-first bootstrap, commit a placeholder `AppIcon.appiconset` with a 1024 px light icon and the required dark/tinted variants; this does not block CI. When David chooses the final design, he can create `AppIcon.icon` in Icon Composer on a Mac and add it to `App/Resources`, keeping `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. Remove the old `AppIcon.appiconset` when migrating so there is only one icon source. Do not try to run the Icon Composer GUI on the Linux workstation.

Sources: [Icon Composer guide](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer), [asset-catalog icon guide](https://developer.apple.com/documentation/xcode/configuring-your-app-icon), [Icon Composer download/requirements](https://developer.apple.com/icon-composer), [APS environment](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment), [Keychain access groups](https://developer.apple.com/documentation/bundleresources/entitlements/keychain-access-groups), and [export compliance key](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption).

## 9. Starter Fastlane files

Use a root-level layout for the new app:

```text
project.yml
Gemfile
Gemfile.lock
fastlane/Fastfile
fastlane/Appfile
fastlane/Matchfile
```

### 9.1 `Gemfile`

```ruby
source "https://rubygems.org"

gem "fastlane", "2.243.0"
```

There is no CocoaPods or app-icon plugin in a pure SwiftPM/SwiftUI project. Commit the generated lockfile and use `ruby/setup-ruby` with `bundler-cache: true`. If a particular Ruby 3.4/Fastlane combination needs `abbrev`, add it only after a real bundle/install test rather than copying `cawcaw` blindly.

### 9.2 `fastlane/Appfile`

```ruby
app_identifier("com.davidbirks.localaichat")
# Add dev_portal_team_id/itc_team_id only if the account has multiple teams.
# API-key authentication replaces apple_id/password setup.
```

### 9.3 `fastlane/Matchfile`

```ruby
git_url(ENV.fetch("MATCH_GIT_URL", "https://github.com/dbirks/ios-certificates.git"))
git_branch(ENV.fetch("MATCH_GIT_BRANCH", "master"))
storage_mode("git")
type("appstore")
app_identifier(["com.davidbirks.localaichat"])
```

The explicit `master` branch is required for the inspected repository. Keep the URL in a repository/environment variable if desired; it is metadata, while the deploy key and Match password are secrets.

### 9.4 `fastlane/Fastfile`

```ruby
default_platform(:ios)

APP_IDENTIFIER = "com.davidbirks.localaichat"
XCODE_PROJECT = "LocalAIChat.xcodeproj"

platform :ios do
  before_all do
    setup_ci if ENV["CI"]
  end

  private_lane :load_asc_api_key do
    app_store_connect_api_key(
      key_id: ENV.fetch("ASC_KEY_ID"),
      issuer_id: ENV.fetch("ASC_ISSUER_ID"),
      # Store the raw PEM .p8 content here. If storing base64 instead,
      # set is_key_content_base64: true explicitly.
      key_content: ENV.fetch("ASC_PRIVATE_KEY"),
      is_key_content_base64: false,
      duration: 1200,
      in_house: false
    )
  end

  lane :testflight do
    load_asc_api_key

    version = ENV.fetch("MARKETING_VERSION")
    increment_version_number(
      version_number: version,
      xcodeproj: XCODE_PROJECT
    )

    # Numeric build numbers only. initial_build_number: 0 makes the first
    # build in a new version train become 1 after the increment below.
    latest = latest_testflight_build_number(
      app_identifier: APP_IDENTIFIER,
      version: version,
      initial_build_number: 0,
      api_key: lane_context[SharedValues::APP_STORE_CONNECT_API_KEY]
    )
    build_number = latest.to_i + 1
    increment_build_number(
      build_number: build_number,
      xcodeproj: XCODE_PROJECT
    )

    force_write = ENV["MATCH_FORCE_WRITE"] == "true"
    match(
      type: "appstore",
      api_key: lane_context[SharedValues::APP_STORE_CONNECT_API_KEY],
      readonly: !force_write,
      force: force_write,
      keychain_name: "build.keychain",
      keychain_password: ""
    )

    build_app(
      scheme: "LocalAIChat",
      configuration: "Release",
      export_method: "app-store",
      clean: true,
      include_symbols: true,
      output_directory: "output",
      output_name: "LocalAIChat.ipa",
      xcargs: "DEVELOPMENT_TEAM=#{ENV.fetch('APPLE_TEAM_ID')}",
      export_options: {
        method: "app-store",
        signingStyle: "manual",
        provisioningProfiles: {
          APP_IDENTIFIER => "match AppStore #{APP_IDENTIFIER}"
        }
      }
    )

    pilot_options = {
      ipa: "output/LocalAIChat.ipa",
      skip_waiting_for_build_processing: false,
      uses_non_exempt_encryption: ENV["USES_NON_EXEMPT_ENCRYPTION"] == "true"
    }

    if ENV["DISTRIBUTE_EXTERNAL"] == "true"
      upload_to_testflight(pilot_options.merge(
        skip_submission: false,
        distribute_external: true,
        groups: [ENV.fetch("TESTFLIGHT_GROUP")]
      ))
    else
      # Routine main/tag builds upload without requesting external distribution.
      upload_to_testflight(pilot_options.merge(skip_submission: true))
    end
  end
end
```

Fastlane's `build_app` documentation says Match can supply provisioning profiles automatically; the explicit mapping above is retained to make the bundle/profile contract visible and to avoid stale hardcoded profile names. `latest_testflight_build_number` is scoped to a version train; `initial_build_number: 0` handles an empty train. Use numeric build numbers and serialize releases. If a build number contains dots or non-numeric text, replace this simple `to_i + 1` logic with an App Store Connect API-based allocator rather than truncating it.

The API-key token duration is capped at 1200 seconds by Fastlane. If a long build/upload exceeds that window, reload the key before the next Apple operation rather than switching to an interactive Apple ID/2FA login.

## 10. Release-job setup details

### 10.1 Version selection

Before calling the lane, derive one value and validate it:

```bash
if [[ "$GITHUB_REF" == refs/tags/v* ]]; then
  version="${GITHUB_REF_NAME#v}"
else
  version="${INPUT_VERSION:-1.0.0}"
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
  echo "Expected an X.Y.Z version" >&2
  exit 1
}
echo "MARKETING_VERSION=$version" >> "$GITHUB_OUTPUT"
```

Set `INPUT_VERSION` from the manual input for dispatch runs, or from the `MARKETING_VERSION` variable for routine `main`/`workflow_run` builds. Do not let release-please create a tag that triggers deployment before the CI gate; use reviewed tags or a separate approved release workflow.

### 10.2 Match SSH and temporary keychain

The release job needs a private-key file without printing it:

```bash
mkdir -p "$RUNNER_TEMP/match-ssh"
printf '%s\n' "$MATCH_DEPLOY_KEY" > "$RUNNER_TEMP/match-ssh/id_ed25519"
chmod 600 "$RUNNER_TEMP/match-ssh/id_ed25519"
# Prefer GitHub's pinned published host key over an unreviewed ssh-keyscan.
ssh-keyscan github.com >> "$RUNNER_TEMP/match-ssh/known_hosts"
echo "GIT_SSH_COMMAND=ssh -i $RUNNER_TEMP/match-ssh/id_ed25519 -o IdentitiesOnly=yes -o UserKnownHostsFile=$RUNNER_TEMP/match-ssh/known_hosts" >> "$GITHUB_ENV"

security create-keychain -p "" build.keychain
security list-keychains -s build.keychain
security default-keychain -s build.keychain
security unlock-keychain -p "" build.keychain
security set-keychain-settings -t 3600 -u build.keychain
```

Pass `MATCH_DEPLOY_KEY` from the GitHub secret, `MATCH_PASSWORD` from the secret, and the repository URL/branch from variables. Clean up the temporary keychain and SSH directory with `if: always()`. A read-only deploy key is sufficient for normal read-only Match; write access is needed only for the one-time bootstrap/force-write operation. An HTTPS fine-grained token is an alternative, but do not combine multiple authentication mechanisms accidentally.

### 10.3 Preflight checks

The first run of each runner configuration should print and record:

```bash
xcode-select -p
xcodebuild -version
xcrun simctl list runtimes available
xcrun simctl list devices available
xcodegen --version
bundle exec fastlane --version
```

Then pin the exact simulator destination used in the workflow. The examples use `iPhone 17` / iOS 26.5 on `macos-26`; the official manifest also lists iPad Pro 13-inch (M5) on that runtime. Do not use a wildcard OS when reproducible screenshots matter.

## 11. Simulator unit tests, UI tests, and screenshots

### 11.1 Separate the test phases

Use the shared scheme generated by XcodeGen:

```bash
# Fast unit/snapshot tests; no UI interaction required.
xcodebuild test \
  -project LocalAIChat.xcodeproj -scheme LocalAIChat \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -only-testing:LocalAIChatTests \
  -resultBundlePath test-results/unit.xcresult

# UI tests are serial so screenshot captures do not race each other.
xcodebuild test \
  -project LocalAIChat.xcodeproj -scheme LocalAIChat \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -only-testing:LocalAIChatUITests \
  -disableConcurrentTesting \
  -resultBundlePath test-results/ui.xcresult
```

Repeat the UI phase with an iPad destination for the iPad landscape board. Use a fresh simulator boot per job and deterministic launch arguments/fixtures. Disable animations or honor Reduce Motion in the test environment; use scripted mock-server responses rather than real network timing.

### 11.2 Capture PNGs from XCUITest

A screenshot test can write to a temporary directory and attach the same image to the `.xcresult`:

```swift
import XCTest

final class ScreenshotSuite: XCTestCase {
    func testHome() {
        let app = XCUIApplication()
        app.launch()
        // Navigate to the deterministic screen and wait for quiescence.

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CI-Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        guard let png = XCUIScreen().screenshot().pngRepresentation else {
            XCTFail("Could not capture screenshot")
            return
        }
        let url = directory.appendingPathComponent("home-iphone.png")
        try? png.write(to: url)
        let attachment = XCTAttachment(image: png)
        attachment.name = "home-iphone.png"
        add(attachment)
    }
}
```

After the UI test, recover PNGs from the simulator's device data directory (both the app and test-runner containers are below it):

```bash
mkdir -p screenshots
DEVICE_ID=$(xcrun simctl list devices available -j | jq -r \
  '.devices["iOS 26.5"][] | select(.name == "iPhone 17") | .udid' | head -n 1)
find "$HOME/Library/Developer/CoreSimulator/Devices/$DEVICE_ID/data" \
  -type f -path '*/CI-Screenshots/*.png' \
  -exec cp -n {} screenshots/ \;
```

Also retain the `.xcresult` because attachments and failure diagnostics are more reliable than a best-effort file copy. If in-process capture is flaky, use `xcrun simctl io "$DEVICE_ID" screenshot screenshots/manual.png` as a fallback for a known screen/state. Upload both `screenshots/**/*.png` and `test-results/**/*.xcresult` with `if: always()`.

For the Linux orchestrator, download the artifact and visually inspect it against `design/handoff/screens/`; simulator rendering should be compared for layout, tokens, copy, and accessibility labels rather than expecting the handoff's stand-in font glyphs to match exactly.

## 12. One-time prerequisites for David (`dbirks`)

These are the manual/portal items to turn into GitHub Issues. Do not put any secret value in an Issue.

- [ ] Confirm an active Apple Developer Program membership, 2FA, the correct team, and App Store Connect access. Choose least-privilege **App Manager** (Admin is broader than necessary).
- [ ] Confirm the final bundle ID. The examples use `com.davidbirks.localaichat`; if David chooses another owned reverse-DNS ID, change `project.yml`, `Appfile`, `Matchfile`, the Fastfile mapping, and the CloudKit container together.
- [ ] Confirm the final display name and icon. “Local AI Chat” is a working name only; the handoff says the name/icon are open.
- [ ] Create or verify the explicit App ID with **iCloud/CloudKit**. Associate `iCloud.com.davidbirks.localaichat` (or the final equivalent). Enable Push Notifications only if the app uses push; enable Keychain Sharing/App Groups only if sharing is actually required.
- [ ] Create the App Store Connect app record with the same bundle ID, a unique SKU, primary language, and company/app name. Complete the initial privacy and export-compliance review.
- [ ] Generate an App Store Connect API key with App Manager access. Record its key ID and issuer ID and securely store the `.p8` content as a GitHub secret. Choose one encoding convention: raw PEM (the starter default) or base64 with `is_key_content_base64: true`.
- [ ] Keep `dbirks/ios-certificates` private. Confirm its `master` branch, add a deploy key with read access for normal CI (write only for bootstrap), and set a strong Match password in the secret store.
- [ ] Bootstrap Match for the new App Store bundle ID once. Verify that the generated App Store profile contains the CloudKit entitlement/container and, if used, the correct Push environment. Do not reuse the existing `app.cawcaw` or tvOS profiles.
- [ ] Configure GitHub Environment `testflight` and the required approver (or a separate approval environment for manual/external releases). Add only these proposed names (values stay in GitHub): secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_PRIVATE_KEY`, `MATCH_PASSWORD`, `MATCH_DEPLOY_KEY`; variables `MATCH_GIT_URL`, `MATCH_GIT_BRANCH=master`, `APPLE_TEAM_ID`, `MARKETING_VERSION`, `TESTFLIGHT_GROUP`, and an explicitly approved `USES_NON_EXEMPT_ENCRYPTION` value.
- [ ] Decide export compliance with the final TLS/pinning implementation. Set `ITSAppUsesNonExemptEncryption` and the Fastlane option consistently; do not blindly copy `cawcaw`'s `false`.
- [ ] Prepare the final light/dark/tinted 1024 px icon assets, or use the placeholder asset catalog until Icon Composer is available on a Mac. Keep one icon source in the target.
- [ ] Create the external TestFlight group and add testers/invite details. Supply the Beta App Description, feedback email, changelog, and review/contact information. The first external build may require Apple review; routine upload-only builds do not automatically become external releases.
- [ ] Test CloudKit invitations, zone-wide sharing, private zones, and per-device Keychain behavior on real devices with two Apple IDs. Simulator tests cannot prove the complete sharing/APNs/Keychain flow.
- [ ] Require `ci.yml` through branch protection and create an approved release tag only after a green run. Confirm the `testflight` Environment and concurrency settings before the first upload.

`fastlane produce` can create an app and, in its CLI, create/associate iCloud containers and enable application services. It is optional bootstrap automation, not a replacement for David's API-key/secret setup or for verifying entitlements. If David wants to use it, inspect the pinned Fastlane 2.243.0 `produce --help`, use the API key where supported, and review every portal write before running it. The steady-state pipeline should not call `produce` on every build.

## 13. Risks and gotchas

| Risk | Why it matters / mitigation |
|---|---|
| Copying `cawcaw` architecture | It is Capacitor/React with CocoaPods and iOS 15 settings, not the requested SwiftUI/SPM app. Start from `project.yml` instead. |
| Wrong Match branch | The certificates repository defaults to `master`; Match defaults to `main` unless `git_branch` is set. |
| Read-only first Match run | The new bundle ID has no profile in the inspected repository. Bootstrap once with explicit write access, then keep CI read-only. |
| API-key encoding mismatch | `cawcaw` documents base64 but does not set `is_key_content_base64`; the starter makes the encoding explicit. |
| Profile/entitlement mismatch | CloudKit, Push, App Groups, and Keychain Sharing must agree across the App ID, entitlements, and Match profile. Codesigning can fail even when the project builds. |
| Hardcoded signing names | Avoid `app.cawcaw`-style profile names and `xcargs` that override the whole signing configuration. Generate the profile name from the confirmed bundle ID. |
| Keychain misunderstanding | Ordinary per-device Keychain storage needs no access-group entitlement. Sharing and iCloud sync are separate capabilities. |
| Xcode runner drift | `macos-latest` and `latest-stable` can move; `latest` can select a beta/RC. Pin the label and exact stable Xcode. |
| Xcode 16.4 on `macos-15` | It cannot compile iOS 26 SwiftUI APIs. Use `macos-26`/26.6 or explicitly select an installed 26.x/27.x stable version. |
| Xcode 27.3 RC | The dedicated image contains it; pin 27.1 or another verified stable release for releases. |
| Generated project edits | `.xcodeproj` is ignored and regenerated; version/build changes must be applied in the same CI run from workflow inputs, not assumed to persist in Git. |
| SwiftPM lockfile drift | An ignored generated workspace can resolve different remote dependencies. Pin versions/revisions or deliberately manage a stable lockfile. |
| Build-number races | Two release jobs can read the same latest number. Use the non-cancelling concurrency group and numeric build numbers. |
| Version-train behavior | `latest_testflight_build_number` is version-scoped; an empty train needs `initial_build_number`. Do not mix timestamp and App Store Connect numbering. |
| External TestFlight assumptions | Uploading, processing, Apple review, group distribution, and tester notification are separate states. Keep upload-only and external-release paths distinct. |
| Export compliance | Custom TLS/self-signed behavior needs review; an incorrect `false` can cause submission problems. |
| Icon source conflict | An `.icon` file replaces the app-icon asset catalog in current Xcode. Do not leave two competing AppIcon sources. |
| Secret leakage/logging | Do not echo private keys or token prefixes. Use `$RUNNER_TEMP`, masked secrets, cleanup, and no secrets in PR workflows. |
| SSH host verification | `ssh-keyscan` without a pinned expected host key is a trust risk. Pin GitHub's host key or use a carefully scoped HTTPS credential. |
| Long API-key sessions | Fastlane's 1200-second token limit can expire during a long build; reload authentication before upload if needed. |
| Simulator-only validation | CloudKit sharing, APNs, and real Keychain behavior require real-device/two-account tests. |

## 14. Sources and verification trail

Primary repository sources (inspected revision above):

- `https://github.com/dbirks/cawcaw/tree/8f26f22cb6fda27e538f1419e133fcb624629702`
- `.github/workflows/build.yaml`, `claude.yml`, `e2e.yaml.hold`, `release-please.yaml`
- `ios/fastlane/Fastfile`, `ios/fastlane/Matchfile`, `ios/Gemfile`, `ios/App/App.xcodeproj/project.pbxproj`, `ios/App/App/Info.plist`
- `https://api.github.com/repos/dbirks/ios-certificates/branches` and `https://api.github.com/repos/dbirks/ios-certificates/git/trees/master?recursive=1` (metadata only)

Current tool documentation and release APIs:

- `https://github.com/actions/runner-images/blob/main/README.md` and the three macOS manifests linked in §4.1.
- `https://api.github.com/repos/actions/checkout/releases/latest`
- `https://api.github.com/repos/ruby/setup-ruby/releases/latest`
- `https://api.github.com/repos/maxim-lobanov/setup-xcode/releases/latest`
- `https://api.github.com/repos/fastlane/fastlane/releases/latest`
- `https://api.github.com/repos/yonaskolb/XcodeGen/releases/latest`
- `https://api.github.com/repos/XcodesOrg/xcodes/releases/latest`
- `https://github.com/maxim-lobanov/setup-xcode/blob/master/README.md`
- `https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md`

Fastlane documentation:

- [Match](https://docs.fastlane.tools/actions/match/) — read-only CI recommendation, Git storage layout, device/profile behavior.
- [App Store Connect API key](https://docs.fastlane.tools/actions/app_store_connect_api_key/) — key fields and base64 option.
- [`build_app`/`gym`](https://docs.fastlane.tools/actions/gym/) — project/scheme, export options, output naming, Match profile mapping.
- [`latest_testflight_build_number`](https://docs.fastlane.tools/actions/latest_testflight_build_number/) — version-train behavior and `initial_build_number`.
- [`upload_to_testflight`/`pilot`](https://docs.fastlane.tools/actions/pilot/) — upload, processing, distribution, groups, beta information, and App Manager role.
- [`produce`](https://docs.fastlane.tools/actions/produce/) — optional app/iCloud-container bootstrap.
- [Continuous integration](https://docs.fastlane.tools/best-practices/continuous-integration/) — noninteractive CI and tag/manual deployment guidance.

Apple documentation:

- [Icon Composer](https://developer.apple.com/documentation/xcode/creating-your-app-icon-using-icon-composer) and [asset-catalog icons](https://developer.apple.com/documentation/xcode/configuring-your-app-icon).
- [APS environment](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment), [Keychain access groups](https://developer.apple.com/documentation/bundleresources/entitlements/keychain-access-groups), and [associated domains](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.associated-domains).
- [`CKShare(recordZoneID:)`](https://developer.apple.com/documentation/cloudkit/ckshare/init(recordzoneid:)) and the export-compliance key linked in §8.4.

Local product sources: `design/handoff/README.md` (SwiftUI iOS 26+, CloudKit family library, Keychain rule, open name/icon) and `docs/research/07-swift-architecture-testing.md` (planned package/project/test layout). The latter's old `macos-15` workflow sketch is superseded by the official current manifests above.

### Final verification checklist for the implementation worker

- [ ] Parse every YAML code block with a YAML 1.2-aware parser; check the generated `project.yml` with `xcodegen dump` on macOS.
- [ ] Run `ruby -c fastlane/Fastfile` and `bundle install` with the committed lockfile on the selected Ruby.
- [ ] Run the macOS preflight, unit tests, UI tests, and artifact download/visual inspection in §11.
- [ ] Perform one read-only Match sync and one upload-only TestFlight build before enabling external distribution.
- [ ] Search the final document for accidental secret values and confirm `/tmp/cawcaw-inspect` is absent.

