# handrail-sdk-bug-reporter-flutter

Reusable Flutter package for submitting Handrail mobile bug reports.

The report sheet accepts PNG, JPEG and ZIP files. You can attach up to eight items including the optional captured screenshot, with 5 MiB per selected file and 15 MiB total for a batch.

## Usage

```yaml
dependencies:
  handrail_bug_reporter:
    git:
      url: https://github.com/c0x65o/handrail-sdk-bug-reporter-flutter.git
      ref: <full SDK commit SHA>
```

The Dart package name remains `handrail_bug_reporter`, so app imports stay:

```dart
import 'package:handrail_bug_reporter/handrail_bug_reporter.dart';
```

Pin the public HTTPS Git repository to a full commit SHA and commit the matching pubspec.lock.

Submitted payloads include SDK diagnostics under explicit fields:

- `reporter_sdk_version`
- `reporter_sdk_commit`
- `reporter_sdk_ref`

The package version is owned by `pubspec.yaml`. Handrail's shared version-bump
operation regenerates the runtime SDK version through
`.handrail/version-mirrors.json`; do not edit the mirrored default directly.
Build systems may override `HANDRAIL_BUG_REPORTER_SDK_COMMIT`,
`HANDRAIL_BUG_REPORTER_SDK_REF`, or `HANDRAIL_BUG_REPORTER_SDK_VERSION` with
`--dart-define` when stamping immutable release builds; apps should not
hard-code these values in their reporter config.

The SDK treats reporting and production submission as enabled by default once
the public Handrail config and report token are present. Pass
`enabled: false` or `allowProductionReporting: false` only for projects that
intentionally opt out or require profile-gated production reports.

Configure the reporter with Handrail's immutable project ID. The SDK submits
that value as `project_id`; slug-based lookup is retained only as a deprecated
compatibility path for apps built with an older integration:

```dart
HandrailBugReporterConfig(
  projectId: const String.fromEnvironment('HANDRAIL_BUG_REPORT_PROJECT'),
  environment: const String.fromEnvironment('HANDRAIL_BUG_REPORT_ENV'),
  appVersion: appVersion,
  buildNumber: buildNumber,
  reportToken: const String.fromEnvironment('HANDRAIL_BUG_REPORT_TOKEN'),
  usernameProvider: () async => appAuth.currentUser?.displayName,
  applicationSessionTokenProvider: () async =>
      appAuth.currentSession?.rawToken,
);
```

### Impact and Handrail severity

Flutter and web reporters share the same four-level contract:

| UI label | `HandrailBugImpact` | Handrail severity |
| --- | --- | --- |
| Critical | `HandrailBugImpact.critical` | `sev1` |
| High | `HandrailBugImpact.high` | `sev2` |
| Moderate | `HandrailBugImpact.moderate` | `sev3` |
| Low | `HandrailBugImpact.low` | `sev4` |

New custom integrations should set the typed
`HandrailBugReportDraft.impact`. The SDK submits its canonical value through
the existing `severity` intake field. Existing callers that set `severity`
remain source compatible: display labels, `Medium`, and `sev1` through
`sev4` are normalized before submission. The built-in report sheet defaults
to Moderate and displays these exact four choices.

`username` and `usernameProvider` are optional. When a non-blank username is
available, the SDK includes it in manual and crash report payloads so Handrail
can display who submitted the report. Use `usernameProvider` when the signed-in
user can change while the app is running; a provider value takes precedence
over the fixed `username` value. These fields are display-only compatibility
metadata. A username, profile key, or public report token does not authenticate
the reporter and grants no workflow, repair, deployment, or policy authority.

### Authenticated reporter attribution

`applicationSessionTokenProvider` is an optional asynchronous callback that
returns the raw token for the application's current authenticated session. The
SDK resolves it immediately before every manual report, crash report, and
queued-crash retry and sends it only in the
`x-handrail-application-session-token` request header. It never puts the token
in the JSON payload or offline crash queue.

Handrail hashes the token, verifies it against the project/environment-scoped
Known Users session mapping, and derives the stable application user ID from
the session row. The client does not submit a trusted user ID. Missing,
expired, revoked, ambiguous, or invalid sessions leave attribution unverified.
Authentication selects the reporter's Default, User, or Full Access policy
column but does not grant repair or deployment authority by itself.

### Automation policy

When the report sheet opens, the SDK calls
`GET /api/mobile-bug-reports/policy` with the same report-token and current
application-session headers used for submission. Handrail resolves the current
reporter server-side and returns only that reporter's role policy; the SDK
never downloads the Known Users directory.

The form shows the role's automatic-fix threshold and the production threshold
for the selected impact as read-only context. The reporter cannot choose
staging or production deployment. Handrail decides delivery only after impact
and change risk are verified against project policy.

Policy discovery is best-effort and falls back after five seconds by default.
If it is unavailable or stalls, ordinary bug reporting remains available. Apps may set
`policyDiscoveryTimeout` to a different bounded duration; it does not affect
report submission. When an application-session provider is configured, the SDK
briefly re-resolves it after an unverified response so opening the sheet during
auth hydration does not permanently hide the authenticated policy.

Never copy the raw session token into static reporter config, browser storage,
preferences, local databases, files, logs, analytics, breadcrumbs, crash
metadata, or error evidence. For web applications whose session is held in an
HttpOnly cookie, forward the token from an authenticated same-origin server
handler; do not expose the cookie to browser JavaScript.

#### Migrating from username attribution

Existing integrations can keep `username` or `usernameProvider` for display.
Add `applicationSessionTokenProvider` after Config has a Known Users stable ID
and session mapping. Do not turn the public report token into an application
session token. If there is no current authenticated session, return `null`;
ordinary bug submission continues without verified attribution.

### Report update notifications

The manual report sheet now supports an unchecked, report-scoped **Email me
when this is fixed** opt-in. Handrail makes the control available dynamically
only when the current application session resolves to a verified Known User
whose configured Display/email value is a valid email address:

```dart
HandrailBugReporterConfig(
  // existing report configuration...
  applicationSessionTokenProvider: () async => authSession.rawToken,
  notificationsEnabled: true,
)
```

The SDK receives only a masked recipient hint and never asks for or sends a
manual email address. After Handrail accepts the report, the SDK posts explicit
consent to `/api/mobile-bug-reports/bugs/:bugId/subscription`; Handrail verifies
the session again and derives the recipient from Known Users. Subscription
failure is shown separately and never changes the accepted report to an error.
Handrail sends one email after release evidence confirms the fix is available
in the environment where the report originated; internal Fixed and Deployed
transitions do not each send mail. The message includes a report-scoped
unsubscribe link. Existing apps remain
source compatible; legacy reporter-email config is ignored and deprecated.

## Crash capture

When `HandrailBugReporter` is mounted with a complete submission config, the
SDK also installs bounded crash capture. It forwards `FlutterError.onError`,
`PlatformDispatcher.instance.onError`, and recent `debugPrint` output into the
same `/api/mobile-bug-reports` intake with `source: handrail_flutter_sdk`.

Apps can add breadcrumbs to the crash payload without coupling to a separate
logging sink:

```dart
HandrailCrashReporter.recordLog(
  'Remote deploy screen opened',
  category: 'navigation',
  context: <String, Object?>{'route': '/deployments'},
);
```

Crash submissions include the app route, version/build, commit SHA, device/OS,
exception type, stack trace, recent logs, reporter SDK metadata, and structured
crash metadata. Existing error handlers still run after the Handrail reporter,
so Sentry or app-local handlers keep their current behavior.

### History policy compatibility

Verified policy discovery exposes `HandrailBugAutomationPolicy.allUsersHistory`
(default false). Only literal server opt-in plus verified identity sets it true.
Verified users can open Report history in the reporter sheet. The SDK checks the current session and policy before each read. The server controls who can answer each clarification.

### Older version warning

Opening a report checks Play's offer to this installation or the public
App Store listing in the installed app's storefront. Handrail matches it to a
released build of the same app, platform, flavor and environment. Missing
evidence, network errors and timeouts leave the normal report sheet available.
The update action opens the store. Submit Bug Anyway opens the regular form
and includes the offered build in metadata for the Bugs list.

For channels such as TestFlight, supply HandrailBugReporterConfig.updateProvider
only when your distributor can verify current availability for the individual
tester and open that channel. Return null for unknown access or pending review.
The SDK never infers TestFlight membership from a sandbox receipt.
