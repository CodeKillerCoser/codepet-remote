# CodePet Remote architecture

The codebase follows an inward dependency rule:

```text
features (Flutter UI) ──> application ──> core/domain
                              ^
                              │ implements application ports
gateway / pairing / devices / discovery / security
```

1. `lib/core/domain` owns stable identities, entities, value objects, and state
   transitions. It cannot import Flutter, I/O, generated SDKs, application code,
   or infrastructure.
2. `lib/application/ports` defines the contracts implemented by infrastructure:
   `GatewayClient`, `DeviceRepository`, device identity, and pairing exchange.
3. `lib/application` owns use-case orchestration. `DeviceSession`, conversation
   detail/search controllers, cursor fences, reconnect policy, and pairing
   coordination are pure Dart and depend only on Core and application ports.
4. `lib/gateway`, `lib/pairing`, `lib/devices`, `lib/discovery`, and
   `lib/security` are outer adapters. They may depend inward and on Flutter,
   platform APIs, generated SDKs, TLS, and storage.
5. `lib/features` owns widgets and ephemeral presentation state. It calls
   application controllers/use cases and never reaches a Gateway client,
   transport, generated DTO, credential store, or TLS implementation directly.
6. `lib/app` is the composition root. It chooses concrete adapters and wires
   them to application ports.

These rules are executable in `test/architecture/layering_test.dart`; a new
forbidden import fails CI.

## Application ownership

### Device connection and Provider business data

`DeviceSession.connect()` completes after transport authentication, Gateway handshake
and event subscription are installed. It publishes `online` before describing
Providers or loading projects and conversations. Those reads cannot close the
device session or postpone its availability subscription. Actual transport/event
stream failure and authentication/handshake errors retain their connection failure
and recovery behavior.

Each Provider has independent `ProviderDataState` values for capabilities, projects
and conversations. Initial reads run separately with a ten-second budget; a failure
retains cached content and a local retry action. Recent already owns its independent
controller. Unknown capabilities show a loading/error state, not an unsupported
capability assertion. Manual retry only repeats the affected read, never reconnects
the device or replays a write/turn. Lazy loading still fetches lists only for the
selected Provider.

Business loading and pagination use Provider epochs as well as device runtime
generations. Provider restart, removal/reinstallation, capability revision or
availability changes retire old requests. Per-Provider/scope in-flight tokens keep
old completions from clearing a replacement request's gate, and a pending page in
one tab cannot block paging in another. Each list request opens its own event window
before the read and reconciles the returned snapshot fence with later events.

The response can arrive before its boundary event: `GatewayEventWindow` waits
up to five seconds for that exact opaque cursor before installing the snapshot.
Stream errors/completion or closing the window interrupt the wait. Ownership is
checked again after synchronization so retired Provider/runtime requests cannot
publish old data. The protocol adapter keeps cursor-only markers for unknown or
unsupported events in its window stream while omitting them from business events.
This preserves a valid fence without interpreting future payloads. Host snapshot
cursors must belong to the public subscription; local-only notices use separate
replay/live budgets and never advance the remote snapshot fence.

`device_session_provider_loading.dart` owns this loading policy;
`device_session_pagination.dart` owns independent paging;
`device_session_runtime_lease.dart` preserves the operation lease API; and
`device_session_projection.dart` owns projection helpers. These are parts of the
session library, not additional lifecycle authorities. `ProviderDataNotice` presents
loading/error/retry beside the selected Provider. A failed business request is not
rendered as an offline device.

### Connection status in page headers

The home page keeps `ConnectionTrafficView` above `home-content-scroll`, with
the fixed Provider controls. Its reader belongs to the selected `DeviceSession`;
changing devices replaces the source immediately. Conversation titles show the
device name beneath the title, followed by the channel, upload/download rates
and cumulative bytes from that conversation's session. This is device connection
traffic, not traffic attributed to an individual conversation. Totals reset with
the connection; rates retain the existing three-second averaging window.

Compact metrics align to the leading edge and share one line where space allows.
The channel, upload/download icons and total have small fixed gaps; the visible
total omits the “累计” prefix, while accessibility labels retain the meaning and
direction. Numeric and unit slots reserve widths measured from the active font
and text scaler, with tabular digits and right-aligned values. Changing digits
or B/KiB/MiB units cannot shift neighboring metrics or change wrapping. Compact
values use at most four numeric characters (one decimal below 100, integers
above); full device details retain their existing precision and separate totals.

Conversation metrics use the entire title region below the Provider/title row,
so the Provider icon and expand arrow do not reduce their available width. The
toolbar uses 88 logical pixels with metrics and follows text scaling. Narrow
widths and enlarged text wrap without horizontal scrolling or forced shrinking.
Only the metrics widget refreshes every second; it does not rebuild the timeline
or home list. Missing metrics are hidden rather than showing stale values.

2026-11-07 compact-layout validation: 82 related widget tests passed, including
metric geometry across unit boundaries, 320-pixel enlarged text, actual back
navigation, metadata actions, fixed home header and device switching. Local
Flutter renders with Roboto, a CJK fallback and Material icons were inspected at
320/360/393 pixels: the tested default-font headers fit on one line, while large
text at 320 pixels wraps without clipping. These are widget renders, not a
physical Android installation check.

2026-11-07 validation: home and conversation widget tests cover a fixed header
while scrolling, switching devices, 320-pixel width, enlarged text, metadata
actions and live metric updates. The affected suite passed 88 tests; full
`flutter test --no-pub` passed 442 tests and `flutter analyze --no-pub` was clean.
Widget render inspection verifies geometry, not native Android font rendering;
an updated installed APK has not yet been validated on the user's phone.

- `DeviceSession` owns one Host runtime, reconnection, list projection, and a
  generation-fenced runtime lease. The lease exposes use-case operations, not
  the underlying Gateway client.
- `ConversationSearchController` owns query generation, pagination, stale
  response rejection, and view state.
- `ConversationDetailController` owns snapshot/event fencing, capability
  binding, interaction acquisition and retry, sending, and manual history pagination.
- `ConversationMessageCache`, owned by `DeviceSession`, retains message sources and
  their live event windows across screen navigation.
- `PairDeviceUseCase` owns pairing orchestration and persistence; the LAN
  adapter owns QR/generated DTO validation and pinned HTTPS exchange.

## Conversation entry

Remote enters a writable conversation through Gateway `conversation.resume(limit=20)`.
When interaction acquisition reports a write conflict (or a previous force takeover
failed) for an idle conversation with no active turn,
Remote offers an explicit force takeover action and explains that it ends Codex
processes and tasks outside Codepet management, including independent CLI sessions. Only this action sends `conversation.resume(force=true)`;
normal entry omits force and automatic retries never force. The Host rechecks
activity and preserves Codex processes carrying the harness environment marker
`CODEPET_CODEX_HARNESS`, as well as Codepet itself, before terminating unmanaged
Codex processes.
The action is hidden while acquisition is in flight and runtime fences reject stale results.

Host acquires interaction first, then reuses `conversation.get` for the first page.
The response keeps interaction and history outcomes separate, so a history failure
cannot erase acquired interaction. Codex uses `thread/resume(excludeTurns=true)`;
its raw full-history response does not pass through get's pagination protection.

The controller opens its event window before resume, uses the returned interaction
to enable the composer, and installs only the returned history page. A present empty page is loaded history, not a reason to fetch again.
When interaction is denied and history is absent, get loads read-only history.
Older pages are fetched only when the user asks to see earlier messages,
initially 20 turns per request;
`provider_response_too_large` retries the same cursor at 10, 5, then 1. A first-page
error returned by resume uses this same retry path without repeating acquisition.
Successful acquisition has no renewal timer. Only failed acquisition is retried. Generation checks reject a resumed result
after navigation or reconnection; capability binding includes capabilitiesLoaded
so a complete description with the same revision can restart a pending load.

## Immediate interaction release

Providers advertising `conversation.releaseInteraction` expose an immediate release
in the conversation actions menu. This stops that Provider instance's shared harness
server, including active tasks in its other conversations; it is not a single-turn
interrupt. The response acknowledges `released: true` with `scope: providerInstance`.

Before sending the request, the device session pauses automatic interaction acquisition
for the entire Provider, revokes cached interaction flags, and fences late acquisition
responses. The pause survives navigation, history refresh, and reconnection. It also
survives release errors/timeouts, since the server may already have stopped. The user
can retry release or explicitly select “重新接管” to resume. The Provider must keep
heartbeat and background reads from silently starting a released harness.

## Incremental message sources and eviction

Initial load installs one page with its event-window fence. Older-page requests
prepend unseen `(turnId, itemId)` identities, preserve observed messages and turn
state, and never replace the live event fence. One older-page request runs per
source; failures retain the cursor for retry. Repeated cursors fail visibly.
Deltas append or update the same item; canonical item events replace it in place.
Message order preserves first observation, including output retained across turns.
Terminal turn events stop streaming and update status without fetching history.

The session cache keys sources by routed conversation identity and validates the
runtime/capability binding. Visits and leaving the page update LRU access order;
background events do not. The default capacity is 8 sources, with visible sources
pinned. Idle sources expire after 15 minutes, checked each minute and on access.
Eviction closes the event window and drops the source. A cached source continues
receiving events off screen; returning reuses it while reacquiring interaction.
Opening an evicted source loads a fresh first page. Runtime disconnect/reconnect
clears all sources; Provider generation, revision or availability changes invalidate
that Provider's sources. This avoids treating missed events as a valid cache.

The count and idle timeout limit retained conversations, not the bytes of a single
large, actively viewed conversation. Paging never walks all cursors automatically.
Explicit refresh and recovery after an unknown send outcome fetch the latest page;
normal terminal events do not. Native Codex history projection failures remain an
upstream issue and can still affect a fresh load after cache eviction.

## Connection heartbeat and Provider presence

The Gateway SDK owns a single-in-flight application heartbeat (20 second interval,
10 second request timeout, 60 seconds without a valid pong before failure). It
uses protocol.ping and passes compact Provider summaries through a separate
ProviderSnapshotGatewayClient stream. These snapshots never advance an event
cursor. Socket closure or generation replacement cancels the heartbeat and late
responses are ignored. Provider events received during a ping take precedence
over its later snapshot.

DeviceSession merges status by provider ID and runtime generation, keeps complete
capabilities when the revision is unchanged, and lazily describes new revisions.
Provider health (connecting/online/offline) is distinct from Harness status.
Capabilities arriving after the initial list, or a Provider becoming available,
trigger project loading; summaries with empty methods are not capability denial.
Detail bindings include capability-loaded state, Provider generation and availability.

Host keeps each authenticated connection independently. Host→Provider SDK pings
carry that connection set; a Server-mode Provider instance shares one Harness
Server across every resumed conversation. Leaving detail does not unsubscribe or
release it. In the current Provider SDK, the final client disconnect retains
in-flight requests, active turns and pending approvals; the Harness is stopped
once idle. Host-to-Provider heartbeat loss still forces cleanup, as does explicit
interaction release. The Provider plugin remains running. Multiple phones
connecting to the same Host therefore share the same Server. New Remote, Host,
and SDK versions must be deployed together; old clients lack application pings.

## Generated Gateway boundary

CodePet's JSON Schema and manifest are the single source of truth for Gateway
JSON-RPC. Every request, response, envelope, and event payload crossing the
Gateway boundary must use classes from `codepet_gateway_sdk`. Remote may add a
mapper from generated values to Core domain models, but must not add handwritten
wire DTOs or reconstruct a generated payload as a second protocol model.

Transport implementations only move generated JSON-RPC envelopes. Adding a
Gateway method or field therefore starts in CodePet's protocol source, runs the
CodePet generator, updates the vendored SDK package, and finally updates the
generated-to-domain mapper and feature code.

Provider plugins advertise stable identity metadata through the handshake. The
UI consumes `displayName` and optional `icon`, with a generic local fallback for
older Hosts.

## Persistence and failure boundaries

Device metadata mutations are serialized. Credential replacement rolls back if
metadata commit fails, and forgetting removes local metadata/credentials before
best-effort remote revocation. `dart:io` failures are normalized by adapters to
application failures at the boundary.

## Item metadata and tool text truncation

All Agent item variants accept optional open `_meta` (SDK field `meta`). The mapper preserves it on `GatewayMessage` and through `copyWith`. Provider mappers currently detect oversized text only inside `kind: tool`, retain UTF-8-safe head/tail within 256 KiB per field, and write `_meta.truncations` records with JSON Pointer paths, original/retained byte counts and strategy. The UI derives existing input/output truncation indicators from those records; old per-input/block `truncation` remains a decoding fallback. Unknown metadata stays intact. This policy has no turn/item-count or cumulative page text budget. Remote still fetches all history with an initial 20-turn page, reducing its own request limit only after a final Provider wire overflow. Deploy the regenerated SDK with the Provider because older strict decoders reject the new optional field.

## Android system notifications

`NotificationCoordinator` consumes fenced device-wide events, independently of
conversation screens and the bounded message cache. `TaskOutcome` is a terminal
fact; `InterventionRequest` is a pending/resolved/cancelled/expired request with
an approval/input/decision kind. Current Gateway approvals have structured IDs;
waiting-user-input summaries produce a generic reminder, not an invented question
or a new input submission API. Structured input/decision support still needs a
Host/SDK contract.

The application wires `DeviceSession.onLiveEvent` and the initial conversation
snapshot into the coordinator. It never forwards output deltas to notification
storage. Initial snapshots reconcile waiting states but do not announce old
completions. Terminal events older than ten minutes and interrupted turns do not
alert. A seven-day, 512-entry ledger persists scoped identities, notification IDs,
versions and delivery/resolution state, not message bodies or credentials.
Deduplication is bounded by that retention; it is not an exactly-once guarantee.

Settings are opt-in: task outcomes, intervention requests, content previews and
background connection. Viewing a conversation suppresses its new system alerts;
viewing/dismissing a notification never resolves an approval. Pending changes
update one notification, structured approvals replace generic summaries silently,
and resolution cancels the notification. Preview is off by default; enabling it
still marks the notification private on the lock screen. Android channels allow
independent sound/importance controls. Permission denial leaves the toggle off.

`LocalNotificationAdapter` implements the application port with
`flutter_local_notifications`. Launch payloads contain only scoped routing IDs.
The app validates the paired device and Provider, reconnects if needed, fetches the
current conversation and navigates without submitting an approval. The detail
screen refreshes history before locating a notification target; if an older
result is outside the loaded history page it offers the existing history path.

`CodePetApplication` owns one Flutter engine, including the mDNS bridge, across
Activity recreation. A user-enabled `connectedDevice` foreground service keeps
the process eligible to receive direct-device events while the UI is backgrounded.
It has a low-importance persistent notification and is not sticky: OS/user
termination does not silently restart sessions. It is started only while the
Activity is resumed, or while that service already exists. This does not bypass
Doze, network loss, force-stop or vendor battery restrictions and is not remote
push. The service is stopped when the setting is disabled or all devices are
forgotten.

### Remaining Host/push work

The current Host repository (`CodeKillerCoser/codepet`, inspected at `b84689f`)
already retains active execution and pending approvals after the last Remote
connection disappears. `sdk/rust/codepet-provider-sdk/src/runtime/activity.rs`
tracks these independently of connection presence; `runtime/heartbeat.rs` stops
only when idle while the Host still owns the instance. Host heartbeat loss,
instance removal and explicit release retain forced cleanup semantics. The
Codex vertical tests include offline execution and offline approval retention.
The companion Host SDK implementation
replaces heartbeat lifecycle control with a single activity-based idle scheduler.
Heartbeat handlers never call instance start/stop. Unfinished turns, approvals,
waiting input, admitted requests and uncertain send outcomes prevent automatic
release. Once business activity ends, a separate idle window (default five
minutes) allows release whether the phone is online or offline. Host startup and
history reads can start a fresh Server; startup does not resume all old
conversations. Explicit release and true process/IPC shutdown retain their
existing semantics. The companion Host/Provider changes must be built and
installed; updating this Android App alone does not deploy them.
The SDK runtime test selection was run during the notification change: 21 passed, 2 ignored.
The Codex binary vertical tests were inspected but not rerun. Older Host
installations may still stop tasks on final disconnect and should be
upgraded. No fake client or heartbeat is introduced by this Remote change.

This is process-lifetime retention, not durable task recovery across Host/Provider
restart. This App change does not add a push backend or a durable Host outbox.
A subsequent push adapter needs authenticated per-installation subscriptions,
revocation on unpair, token rotation, a durable Host outbox with retry/expiry,
minimal or encrypted notification payloads, and the same scoped event/request
identities for deduplicating direct and push delivery. The existing cloud RTC
signaling service is not a notification push provider. Authoritative pending
request enumeration/reconciliation is also needed to recover interventions in
unloaded conversations after an offline interval; the current app can reconcile
only received events and loaded conversation snapshots.

### Validation

Pure Dart tests exercise replay/restart deduplication, cross-device identities,
permission denial, delivery failure, stale pending events, resolution, and privacy.
Widget tests cover settings and stale approval navigation. The Android integration
test verifies real channels, notification posting/cancellation and foreground
service start/stop. Run `python3 tool/run_notification_probe.py --device emulator-5580` on an isolated
emulator (`--adb /path/to/adb` if needed). The driver allows the permission prompt,
taps the intervention notice, backgrounds the app with Activity destruction
enabled, and taps the subsequent outcome notification. It restores the emulator
setting afterward.
This verifies Activity recreation with the retained engine. It does not simulate
process-death cold launch, Doze survival, or delivery from an offline Host.

## Independent connection engine

`packages/codepet_connection_engine` owns selection, recovery, health and traffic
accounting without Flutter or business dependencies. It has its own Dart tests,
load harness and CI job; see its README for repeatable commands. Candidate IO and
Gateway handover live in `lib/gateway/connection`. The engine only receives target
revisions, cancellation, prepared connections and an activation result.

`createDeviceConnection` is the App composition path for both LAN-only and
LAN/WebRTC operation. `EngineGatewayTransport` validates each candidate before
activation, drains in-flight calls for a healthy upgrade, commits Host ownership,
and resumes the opaque event cursor. Requests are never replayed. SDK heartbeat
and engine probes share one in-flight ping and cached validated pong; the bridge
rewrites sequences per physical socket. Slow WSS/ongoing bulk transfers retain a
bounded 60-second application grace instead of turning the short probe deadline
into a frame transmission deadline. Transport close events trigger recovery;
ordinary RPC timeouts do not.

Android network/link/default-route callbacks and foreground restoration update
inputs via one observer. Background input stops healthy-path optimization but
keeps health and recovery. System VPN routing is preserved. `DeviceSession`
forwards connection/reconnection hints and reflects availability while retaining
its event window; legacy injected clients keep their previous bounded retry
behavior. Replay gaps explicitly fail the business projection and rebuild its
snapshot, rather than dropping events silently.

Channel-control v1 is negotiated via the WSS subprotocol or RTC SDP capability,
then carried outside Gateway business DTOs. DTOs are generated in
`sdk/channel-control`; the canonical source is CodePet's
`protocol/channel/control/v1`. A legacy Host is used without control frames and
without proactive healthy upgrades. Host commits one active connection per
credential/logical session and filters desktop metrics by this ownership.

## Conversation terminal sheet

The conversation toolbar opens Flutter's Material Bottom Sheet with the official
`DraggableScrollableSheet`, snapping to small (35%), large (70%) and full (100%)
heights. Short windows and IME insets raise the minimum to keep controls usable.
Only the handle drags the sheet; the terminal has its own scroll and input.
Size selection has no visible segmented control. One compact title-bar icon
toggles fullscreen and restores the previous partial height; accessible handle
actions can increase/decrease between detents.

`TerminalSessionController` owns one pure-Dart xterm VT model per device and
conversation, retained by `DeviceSession` across sheet routes. Raw PTY bytes use
streaming UTF-8 decoding, preserving ANSI, cursor movement, carriage returns and
alternate-screen semantics. The view reports dimensions to the same Host PTY;
keyboard shortcuts use the emulator's current input mode. The terminal type scale
is adapted from shared theme tokens in `AppTerminalTheme`.

`TerminalGateway` is an optional Host business surface. Its infrastructure adapter
uses generated `terminal.open/read/write/resize/close` methods and discovers
`terminal-pty-v1` through `protocol.describe`. Old Hosts show a local upgrade
message. No terminal failure changes device connection or Provider state, and no
output is converted to conversation messages or sent through the global replay
stream. LAN/RTC authentication and transport remain in their existing layers.

Reads use byte offsets (32 KiB per response); the Host retains a bounded 1 MiB.
A gap is explicit, never silently dropped before feeding the VT parser. The
client reads at most once concurrently and pauses when the sheet/background is
hidden. Phone disconnection does not terminate a live shell. Host restart and
phone process-death restoration are outside the current in-memory lifetime.
Finished Host sessions may expire after 30 minutes without access.

Dismissal detaches; explicit End closes. New terminal first closes the previous
PTY. Inputs are serialized, split into 16 KiB chunks with monotonic sequence
numbers, and never replayed after uncertain acknowledgement. Epoch checks reject
late output from an ended PTY. Both Host and Remote must be upgraded.

Tests cover narrow/landscape/large sheets, keyboard insets, focus, drag snapping,
retained models, UTF-8/ANSI chunks, resize, reconnect and unknown writes. Set
`CODEPET_TERMINAL_PROBE` to the built `codepet-host-terminal-probe` fixture to run
the generated Dart SDK against a real Rust Gateway and shell. This uses a
test-only stdio bridge; it does not replace production channel authentication or
claim real-phone/network acceptance. The Host product record is
`knowledge/20-product/mobile-terminal-sheet.md`.
