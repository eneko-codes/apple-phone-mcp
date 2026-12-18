# CLAUDE.md

Guidance for Claude Code (claude.ai/code) when working in this repository.

## Data rule

Every tool reads. None places, deletes or edits a call. Do not add one. Contacts is not part of this server: names come from the Contacts server.

**Tests run against fakes** — in-memory doubles, and a call history database the suite invents in a temporary directory. Never the owner's real call history or address book, and never out of convenience: the suite exists to catch breaking changes and does not need real data to do that. Every number in a fixture is from the fictional `555-0100` to `555-0199` range that the North American numbering plan reserves for fiction (`+1 212 555 01xx`), or `example.com`.

**Debugging against live data is legitimate, but it is the owner's call, not yours.** Never decide it alone. Ask in chat as an explicit choice they can pick — not a remark inside a longer message — saying exactly what you will run, exactly which live data it would touch, and what it would create, change or delete and whether that is undoable. A yes covers that run only; a wider or different check needs a fresh question. Print counts and structure, never a row: a call history is who someone talked to and when.

**Read paths have a gentle route: `SystemCallStore` takes a `databasePath`,** so work on a copy of `CallHistory.storedata` together with its `-wal` and `-shm` files under a temporary directory you made yourself — never the live file — and delete it in the same session.

## What this is

A local MCP server (Swift 6, stdio transport) for the Phone app's call history. Reads come from `~/Library/Application Support/CallHistoryDB/CallHistory.storedata` (read-only, through the write-ahead log). **That source is private storage with no public interface on macOS, an approved exception to "only native interfaces"**: every public route is unavailable on macOS (see Surface not used), so the database is the only source, and its schema is Apple's private Core Data model. README, this file and the server instructions say so; keep it so. There are no names and no Contacts code, entitlement or usage key: the instructions send the model to the Contacts server. No network, no credential, no cloud API, **no third-party dependency**: `Package.swift` lists none, and the MCP protocol (JSON-RPC over stdio) is `MCPServer.swift` over Foundation. Adding a package needs the owner's say-so.

`MCPServer.swift`, `Value.swift`, `ToolStandard.swift`, `CallLog.swift`, `UserHome.swift` and their tests are the same in every one of the owner's MCP servers: a change to one is made to every copy in the same piece of work. `CallLog.swift` already declares `CallRecord`, the log's own record, so this server's row of the history is `StoredCall`.

`ToolStandard.swift` holds what every tool here must keep to: the longest result, description and error, the time a call may take, the fixed wording of each notice that says what a result left out (`Notice`), and the guard `MCPServer.swift` passes every result through. A tool bounds its own result and says how to get the rest; the guard only catches the one that forgot. `Deadline`, which abandons a call at its time limit, is part of `ToolStandard.swift`.

## APIs

No Apple framework exposes the call history on macOS. Reads are the [SQLite C API](https://www.sqlite.org/c3ref/intro.html) against `CallHistory.storedata`, opened read-only through a [URI filename](https://www.sqlite.org/uri.html) and read through its [write-ahead log](https://www.sqlite.org/wal.html); POSIX `open(2)` plus `errno` is the only way to tell a privacy denial from a missing file.

What the database holds on macOS 27:

- `ZCALLRECORD`: one row per call. `ZDATE` is seconds since 2001-01-01, stored as REAL or INTEGER, so both must be read. `ZORIGINATED` 1 = outgoing. `ZANSWERED` 1 = answered, but 0 on every outgoing call. `ZCALLTYPE` 1 = phone, 8 = FaceTime video, 16 = FaceTime audio, matching `ZSERVICE_PROVIDER` `com.apple.Telephony` / `com.apple.FaceTime`. `ZADDRESS` is plain text, not encrypted. `ZNAME` is usually empty. `ZORIGINATINGDEVICENAME` is empty and there is no `ZDEVICE_ID`.
- `ZHANDLE` + `Z_2REMOTEPARTICIPANTHANDLES`: the participants of each call. The join table's column names embed Core Data entity numbers (2 = CallRecord, 4 = Handle).
- The database is in WAL mode and `callservicesd` writes it. Its `-wal` file can grow larger than the main file, so reads must go through it.

## Surface not used

Before proposing a tool, check it against this list rather than assuming.

- [`INSearchCallHistoryIntent`](https://developer.apple.com/documentation/intents/insearchcallhistoryintent): `API_UNAVAILABLE(macos)` in the SDK header, deprecated on iOS with no replacement, and in any case a request Siri hands *to* an app, not a way to read the history.
- [CallKit](https://developer.apple.com/documentation/callkit): `CXCallObserver` is `API_UNAVAILABLE(macos)`, and it sees calls in progress, never the history.
- The Phone app has no scripting dictionary (`sdef /System/Applications/Phone.app` fails with -192).
- The Phone app's App Intents (`PhoneAppIntents.framework`, private): its `CallRecord` entity has a query, but the only read action is marked not discoverable and is Siri's own plumbing. Private, and free to change.
- Columns not returned because their meaning is not clear: `ZDISCONNECTED_CAUSE`, `ZHANDLE_TYPE`, `ZCALL_CATEGORY`, `ZNUMBER_AVAILABILITY`, `ZAUTOANSWEREDREASON`, `ZFILTERED_OUT_REASON`, `ZSCREENSHARINGTYPE`, `ZORIGINATINGUITYPE`, `ZFACE_TIME_DATA`, `ZJUNK*`, `ZCOMMUNICATIONTRUSTSCORE`, `ZVERIFICATIONSTATUS`, `ZCALLDIRECTORYIDENTITYTYPE`, the extension columns, `ZIMAGEURL`, `ZHASMESSAGE`, `ZINITIATOR`, the UUID columns and `ZHANDLE.ZTYPE`. Add one to `CallColumn` only once its meaning is established.
- `ConversationHistoryManager.recentConversations(matching:)`: exact in shape (handles, date, duration, status, direction, isRead) but unavailable on native macOS; the SDK lists it for Mac Catalyst only, and Apple documents history only from the moment an app becomes the default dialer, an entitlement of iOS and iPadOS.
- Opening a `facetime:` URL: documented, but it places a call, which this server never does.
- `immutable=1` while the file is in use, the online-backup API and copying the file: all three hide or snapshot around the write-ahead log. `immutable=1` is used only when no `-wal`/`-shm` pair exists, i.e. nothing has the database open.

## Commands

```bash
swift build
swift build -c release
swift test
```

```bash
otool -P .build/release/apple-phone-mcp | grep codes.eneko.apple-phone-mcp
```

## Architecture

**Apple silicon only, deliberately.** `scripts/pack.sh` builds for arm64 alone — a plain `swift build -c release`, no `--arch` flags — and fails if the binary holds any other architecture. Do not add an x86_64 slice.

`CallStore` is the seam. `SystemCallStore` → `CallHistoryDatabase` is the only code that speaks SQL. Every tool call opens its own connection, verifies the schema and runs inside one read transaction.

**How a tool keeps to the tool standard here.** Sizes are constants in `ToolCatalog`, and the schemas, descriptions and instructions quote them by interpolation, never as literals. `Arguments.int` moves a quantity (`limit`, `offset`) into its range and collects the sentence that says so; `requiredID` refuses an id outside its range, because the nearest one would name another call; `refuseUnknown` refuses an argument the schema does not list. `phone_list_calls` pages at the source: `CallHistoryDatabase.page` counts and limits in SQL whatever the filter, an address filter included, which the database matches through `address_key`, a SQL function registered on each connection with `AddressKey`'s normalisation. Order is `ZDATE DESC, Z_PK DESC`, which never ties. A progress handler stops a statement once the deadline has cancelled its task, so a long count or sort does not run on unwatched. Results are JSON whose keys are the stored column names (`CallColumn`, `HandleColumn`); `CallColumn.listed` is what a page returns and `CallColumn.allCases` what one call returns, and a column absent from this database is `null` and listed by `phone_status`. `Format` puts the notices (`Notice.page`) before the data and `ToolStandard.fitting` halves a page whose text would still be too long. `phone_get_call` pages the participants of a group call the same way. Every call runs under `Deadline` (`PhoneTools.defaultTimeout`). `BoundsTests` holds each bound, notice and length to this.

## Names and the log

`Format.name(of:)` is what a person sees beside a call's id: the stored name, else the address, else the first participant's value, then the date. `Format.touched(_:)` is what the log sees: the kind of call in words and its date to the minute, with the id, and never a number, an address or a stored name; `NamingTests` fails if one reaches a log line. `InWords` holds the meaning of every coded column. A result with a longer row has a smaller default page: `ToolCatalog.defaultListLimit` is the number of rows a usual page holds, and `BoundsTests` fails if it grows past it.

## Diagnostics

Logs go to stderr through `Diagnostics`, which the host captures (Claude Desktop writes it to `~/Library/Logs/Claude/mcp-server-<name>.log`). stdout is the JSON-RPC stream: never `print`. The API takes no free-form text on purpose. Do not add one, and do not log an argument, a result, an error's `localizedDescription` or an identifier; log a fixed event, the tool name, the error's kind and a duration.
