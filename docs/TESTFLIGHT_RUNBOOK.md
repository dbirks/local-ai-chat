# TestFlight Release Runbook — Local AI Chat

Owner: `dbirks` · Bundle ID: `com.davidbirks.localaichat` · CloudKit container:
`iCloud.com.davidbirks.localaichat` · Match repo: `dbirks/ios-certificates`
(branch **`master`**, not `main`).

This runbook is the human-in-the-loop companion to `fastlane/Fastfile`,
`fastlane/Matchfile`, and `.github/workflows/testflight.yml`. It covers the
one-time portal setup (Issues #2–#3), the one-time Match bootstrap, CloudKit
schema deployment, routine Internal uploads, and External Beta App Review.

**Golden rules**

- Never put a secret value in a GitHub Issue, a commit, or this file. Secrets
  live only in the GitHub `testflight` Environment (see §2).
- Routine builds are **read-only** Match. `force_match_write` is a one-time
  bootstrap switch — leave it off for every normal release.
- Internal and External TestFlight are different states. Uploading a build is
  not the same as distributing it, and External distribution triggers Beta App
  Review. Keep the two paths separate (§5 vs §6).

---

## 1. Prerequisites — Issues #2 and #3

Do these once, in order. They map to GitHub Issues **#2** (Apple Developer
Portal & App Store Connect) and **#3** (GitHub `testflight` Environment secrets
& Match bootstrap).

### 1.1 Apple Developer Portal & App Store Connect (Issue #2)

- [ ] Active Apple Developer Program membership, 2FA on, correct team selected.
      Use least-privilege **App Manager** access for the API key (Admin is
      broader than necessary).
- [ ] Create/verify the explicit App ID `com.davidbirks.localaichat` with
      **iCloud / CloudKit** enabled and container
      `iCloud.com.davidbirks.localaichat` associated. Do **not** enable Push
      Notifications, Keychain Sharing, or App Groups unless the app actually
      uses them — the Match profile must match the entitlements in
      `App/LocalAIChat.entitlements`.
- [ ] Create the App Store Connect app record with the same bundle ID, a unique
      SKU, primary language, and the working display name "Local AI Chat"
      (final name/icon are Issue #4, non-blocking).
- [ ] Generate an **App Store Connect API key** with App Manager access.
      Record the **Key ID** and **Issuer ID**; keep the `.p8` file content
      private. The pipeline stores it as a **raw PEM** secret
      (`is_key_content_base64: false` in `fastlane/Fastfile`) — do not base64
      it unless you also flip that flag.
- [ ] Confirm export compliance: `ITSAppUsesNonExemptEncryption = NO` is set in
      `App/Info.plist` and `uses_non_exempt_encryption: false` in the Fastfile,
      so uploads skip the questionnaire. Re-check if TLS/pinning behaviour
      changes.
- [ ] Complete the App Privacy questionnaire (Data Not Collected) and the
      age-rating questionnaire in App Information.

### 1.2 GitHub `testflight` Environment (Issue #3)

Create the Environment named **`testflight`** (the workflow sets
`environment: testflight`). Add an Environment approver if you want a manual
gate before any upload. Add **only** these values — names, not values, belong
in docs:

| Kind | Name | Notes |
|---|---|---|
| Secret | `ASC_KEY_ID` | From §1.1 |
| Secret | `ASC_ISSUER_ID` | From §1.1 |
| Secret | `ASC_PRIVATE_KEY` | Raw `.p8` PEM content |
| Secret | `MATCH_PASSWORD` | Strong password protecting the Match repo |
| Secret | `MATCH_DEPLOY_KEY` | SSH private key for `dbirks/ios-certificates` (read-only for routine CI; write access only for the bootstrap run) |
| Variable | `APPLE_TEAM_ID` | Your 10-character team ID |
| Variable | `MATCH_GIT_URL` | Default if unset: `git@github.com:dbirks/ios-certificates.git` |
| Variable | `MATCH_GIT_BRANCH` | Must be `master` |
| Variable | `MARKETING_VERSION` | Fallback version for manual dispatch when no input is given |
| Variable | `TESTFLIGHT_GROUP` | External TestFlight group name (only used when `distribute_external` is on) |

The `dbirks/ios-certificates` repo must stay **private**, on branch `master`,
with the deploy key added. Match defaults to `main` if the branch is not set —
`fastlane/Matchfile` pins `master`, and the workflow passes
`MATCH_GIT_BRANCH` explicitly.

---

## 2. One-time Match bootstrap (`force_match_write`)

The first build has no App Store certificate or provisioning profile for
`com.davidbirks.localaichat` in the Match repo, so the first run must write.

1. Confirm `ci.yml` is green on `main` (Linux static checks + `macos-26`
   Xcode 26 tests + screenshots).
2. Confirm §1 is complete and the deploy key has **write** access.
3. Actions → **TestFlight** → **Run workflow** (`workflow_dispatch`):
   - `version`: e.g. `0.1.0` (must match `X.Y.Z`)
   - `distribute_external`: **false** (bootstrap is Internal only)
   - `force_match_write`: **true** ← the only time this is ever on
4. Watch the run. It should: generate the project with XcodeGen 2.49.1, run
   `match` with `force: true` / `readonly: false`, create the App Store
   certificate + profile named `match AppStore com.davidbirks.localaichat`,
   build Release with manual signing, and upload to TestFlight with
   `skip_submission: true`.
5. Verify in App Store Connect → TestFlight that the build appears, and in the
   Match repo that the new certificate/profile were committed to `master`.
6. **Downgrade the deploy key to read-only** (or remove write access) once the
   bootstrap succeeds. Every subsequent run uses read-only Match.

If the bootstrap fails on entitlements, check that the App ID (§1.1) has
CloudKit enabled and that the profile contains the
`iCloud.com.davidbirks.localaichat` container — a profile/entitlement mismatch
fails signing even when the project builds locally.

> Do not use `fastlane produce` as a steady-state step. It is optional
> bootstrap automation only; the portal setup in §1.1 is the source of truth.

---

## 3. Deploy the CloudKit schema to Production

The app uses two `CKSyncEngine` instances (private + shared databases) with
`FamilyLibraryZone` (shared, zone-wide `CKShare`) and `PrivateChatsZone`
(per-user private). Schema changes must be deployed before real-device
two-Apple-ID QA (Issue #5).

1. Open the CloudKit Dashboard: <https://icloud.developer.apple.com> →
   Containers → `iCloud.com.davidbirks.localaichat`.
2. In **Development**, confirm the record types, fields, and indexes match
   `Packages/LocalAIChatCore/Sources/LAPersistence/CloudKitSchema.swift`
   (e.g. `ServerProfile`, `ModelCustomization`, `Conversation`, `Message`,
   `Member`, `MemberStatus`). Test sharing with two Apple IDs on real devices
   in Development first — Simulator tests cannot prove the sharing flow.
3. Go to **Schema → Deploy Schema Changes to Production**. Review the diff
   carefully: **a Production deployment cannot be rolled back** — only new
   changes can be deployed on top.
4. After deploying, re-run the two-device QA: invite a second Apple ID via
   Family Library, confirm shared chats sync, private chats stay private, and
   API keys/TLS pins never appear on the other device.
5. Repeat this section whenever `CloudKitSchema.swift` changes. Routine
   TestFlight uploads do **not** deploy schema — that is a manual step.

---

## 4. Routine Internal TestFlight uploads

Internal testers (≤100 App Store Connect users) need **no Beta App Review** —
builds go live to internal groups immediately after processing.

### 4.1 Via tag (preferred)

```bash
git tag v0.2.0
git push origin v0.2.0
```

The `push: tags: ['v*']` trigger derives `MARKETING_VERSION` from the tag
(`v0.2.0` → `0.2.0`). The Fastfile computes the next build number with
`latest_testflight_build_number(initial_build_number: 0) + 1`, scoped to that
version train, so build numbers stay numeric and monotonic.

### 4.2 Via manual dispatch

Actions → **TestFlight** → **Run workflow**: set `version` (e.g. `0.2.0`),
leave `distribute_external: false` and `force_match_write: false`.

### 4.3 What the workflow does

`xcode-27` runner (Xcode 27.1, Ruby 3.4, XcodeGen 2.49.1) → generate project →
configure Match SSH + temporary `build.keychain` → `bundle exec fastlane ios
testflight` → `match` (read-only) → Release build, manual signing, App Store
export → `upload_to_testflight` with `skip_submission: true`. The concurrency
group `testflight-${{ github.repository }}` is non-cancelling, so two release
jobs never race on build numbers. The keychain and SSH directory are deleted
in an `always()` cleanup step.

### 4.4 After upload

- [ ] Wait for processing in App Store Connect → TestFlight (build shows as
      "Processing" → "Ready to Test").
- [ ] Add the build to the Internal group if it is not automatic.
- [ ] Smoke-test on a real device against your homelab (LiteLLM/Ollama over
      Tailscale Serve or LAN): chat streaming, dictation, read-aloud, image
      generation, live voice, offline banner.
- [ ] Confirm the build number incremented and no `force_match_write` was used.

---

## 5. External TestFlight & Beta App Review

External testers require **Beta App Review** for the first build added to a
group (subsequent builds may not need a full review). Budget **1–3 days** for
the first external build. Uploading alone does not distribute — distribution
is a separate, explicit step.

### 5.1 Distribute externally

1. Make sure the review backend (§5.2) is live and the Test Information in
   App Store Connect carries the same URL/key as the App Review notes.
2. Actions → **TestFlight** → **Run workflow**: set `version`, set
   `distribute_external: true` (requires the `TESTFLIGHT_GROUP` variable),
   leave `force_match_write: false`. The Fastfile then calls
   `upload_to_testflight` with `skip_submission: false`,
   `distribute_external: true`, and `groups: [TESTFLIGHT_GROUP]`.
3. In App Store Connect, submit the build for Beta App Review when prompted.
   Fill in **Test Information** (beta description, feedback email, contact
   info) *before* inviting testers — it is editable anytime.
4. After approval, invite external testers; builds expire after 90 days, so
   plan re-uploads accordingly.

### 5.2 The review backend (Guideline 2.1(a))

The app has no accounts — the "login" is the user's own server, so reviewers
need one provided. Run a throwaway LiteLLM with a couple of local models
(chat, Whisper, TTS, image if available), expose it publicly over
**Tailscale Funnel** (HTTPS, `https://<review-host>.ts.net`), and create a
**disposable virtual key**. Keep it live for the whole review window, then
rotate the key. Put the URL + key in **both** the TestFlight Test Information
and the App Review notes, and update both whenever the backend changes.

Do not rely on a built-in demo mode: Guideline 2.1(a) allows one only with
prior Apple approval, and a mock server cannot exercise real SSE/TLS paths.

### 5.3 App Review Notes — ready to paste

Replace the two placeholders (`<review-host>`, `<disposable-key>`) with the
live values from §5.2. Paste into App Store Connect → TestFlight → build →
**App Review Information → Notes**, and mirror the URL/key into Test
Information.

```text
HOW TO REVIEW
1. Open the app. On the connect screen enter: https://<review-host>.ts.net
2. API key: <disposable-key>  (the key field suffices; no custom header needed)
3. Tap Connect. The "found" screen lists the models on the review server.
4. Chat: send "Hello" — streaming reply with a collapsible thinking block.
5. Mic button: dictate a sentence → transcribed by the review server's Whisper model.
6. Long-press a reply → Read aloud (TTS model on the review server).
7. "+" → Create image → prompt "a red fox in the snow" (image model on review server).
8. Settings › Family library: leave sharing off for review (needs two iCloud accounts).

APP TRANSPORT SECURITY
The review server uses a valid HTTPS certificate (Let's Encrypt via Tailscale).
The app also supports user-entered plain-HTTP addresses on private networks
(http://192.168.x.x, Tailscale 100.64.0.0/10), which the app cannot know at
build time; NSAllowsArbitraryLoads is set for that reason, with a runtime rule
that plain HTTP is only permitted for private/CGNAT/loopback address ranges.
HTTPS is enforced for all public hosts.

PRIVACY
No analytics, no telemetry, no accounts. All data flows only between the user's
device and the user's own server / iCloud. Data Not Collected.
```

### 5.4 Troubleshooting review rejections

| Symptom | Likely cause | Fix |
|---|---|---|
| 2.1(a) "backend not accessible" | Review backend down, key rotated, or Funnel URL changed | Re-verify URL + key from a clean device; update both notes and Test Information |
| ATS / security rejection | Review notes missing the private-range guard explanation | Paste §5.3 verbatim; confirm `NSAllowsArbitraryLoads` + runtime guard in `Packages/LocalAIChatCore/Sources/LANetworking/ATSGuard.swift` |
| Build not eligible for TestFlight | Provisioning profile missing the bundle ID / wrong profile type | Re-run Match bootstrap (§2) with `force_match_write: true` |
| Build number collision | Two release jobs ran concurrently | Wait — the concurrency group is non-cancelling; re-dispatch after the first finishes |

---

## 6. Pre-release checklist

- [ ] `ci.yml` green on the exact commit being released.
- [ ] Version is `X.Y.Z`; tag or dispatch input matches.
- [ ] `force_match_write: false` (unless this is the §2 bootstrap).
- [ ] `distribute_external` matches intent: `false` for Internal, `true` only
      with a live review backend and updated notes.
- [ ] CloudKit schema deployed to Production if `CloudKitSchema.swift` changed.
- [ ] No secrets in the repo, Issues, or this runbook — only names.
- [ ] Real-device smoke test passed on the uploaded build (Issue #5).

## References

- `docs/ARCHITECTURE.md` §4 — CI/CD, TestFlight pipeline, compliance keys.
- `docs/research/01-cawcaw-fastlane-ci.md` §9–§12 — Fastfile/Matchfile
  starters, release-job setup, one-time prerequisites.
- `docs/research/08-reference-apps-and-pitfalls.md` §5 — Internal vs External
  TestFlight, ATS/Tailscale guard, reviewer-access strategy.
- `fastlane/Fastfile`, `fastlane/Matchfile`, `fastlane/Appfile`,
  `.github/workflows/testflight.yml`, `.github/workflows/ci.yml`.
