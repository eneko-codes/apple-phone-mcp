# apple-phone-mcp

A local MCP server, written in Swift, that gives Claude read-only access to the call history of the Phone app on this Mac. It ships as a Claude extension.

**The source is private storage, not an Apple interface.** macOS has no public interface for the Phone app's call history: CallKit's `CXCallObserver`, `CXCall` and `CXCallController` are unavailable on macOS, `INSearchCallHistoryIntent` is unavailable on macOS, `ConversationHistoryManager.recentConversations(matching:)` is unavailable on native macOS, and the Phone app has no scripting dictionary. So this server reads the database the system keeps the calls in, `~/Library/Application Support/CallHistoryDB/CallHistory.storedata`. That is the history shared with the iPhone signed in to the same Apple Account, not only calls taken on the Mac. Its tables and columns are Apple's private Core Data model and can change in any macOS release. macOS protects that folder, so access to it is granted by hand.

The history holds no contact names beyond the one a call stored, usually none. Contacts is a different framework and a different server: look a number up with the Contacts server, then pass it as `number`.

Not affiliated with or endorsed by Apple Inc.

## Tools

A call is named to a person by what the history holds, the name it stored or else the number, and its date, and every result shows that name beside the call's id (`Z_PK`). Codes such as `ZCALLTYPE` carry their meaning in words beside them, in a key ending in ` in words`, and an address says in a key ending in ` is` whether it is a phone number or an email address. The stored column names stay.

| Tool | Effect | What it does |
|---|---|---|
| `phone_status` | read | Checks whether this server can open the call history: access, how many calls, the span they cover, the columns it expected and did not find, and the path of the binary that needs access. It lists no calls. |
| `phone_list_calls` | read | Lists calls, newest first, 12 to a page (at most 50). Filters, combined with AND: `from_date`, `to_date` (both included), `direction`, `kind`, `number`; `limit` and `offset` page. `incoming` is every call received, answered or not, and `missed` those of them not answered: a declined call and one that rang out look the same in the history. |
| `phone_get_call` | read | Reads one call by its id (`call_id`, the `Z_PK` of a listing) and returns every column whose meaning is clear under its stored name, with the participants of a group call a page at a time. |

No tool places, edits or deletes a call, so none asks for `confirm` or `expected_name`.

## Install

### Requirements

- macOS 27.0 or later
- Swift 6.0 or later (Xcode 27 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, takes the icon from `/System/Applications/Phone.app` where that is installed (a neutral drawing otherwise), signs the binary, checks the sandbox and the tools, and writes `dist/apple-phone-mcp.mcpb`. Then open `dist/apple-phone-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permissions

**Access to `~/Library/Application Support/CallHistoryDB`, for the call history.** This has no Info.plist key and no dialog — a server cannot ask for it. Call `phone_status`; if the database is unreadable it names the fix and the exact binary to add, which lives at

```
~/Library/Application Support/Claude/Claude Extensions/local.mcpb.eneko-codes.apple-phone-mcp/server/apple-phone-mcp
```

On macOS 27.3 or later, open System Settings → Privacy & Security → **Files & Folders**, click **+** and add that binary. Inside its entry, click **+** again and add only `~/Library/Application Support/CallHistoryDB`. It takes effect at once. Earlier versions can only grant the whole disk, under **Full Disk Access**, and need Claude Desktop restarted afterwards. A server already listed under Full Disk Access keeps the whole disk until you remove it there.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through `Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so the child cannot inherit Claude.app's own permissions — disk or folder access granted to Claude.app does not reach this server. To check the identifier is embedded:

```bash
otool -P extension/server/apple-phone-mcp | grep codes.eneko.apple-phone-mcp
```

## What it can reach

The server runs inside macOS's App Sandbox with exactly these entitlements, in `Resources/entitlements.plist`:

- Read-only: `~/Library/Application Support/CallHistoryDB/`, the folder that holds the history with its `-wal` and `-shm` files.
- Read-write: `~/Library/Logs/codes.eneko.mcp/`, for the log.

It cannot change any other file or use the network. The sandbox is a second limit, not a permission: the history belongs to another app, and macOS refuses it without asking, so access is granted by hand as described above.

## Log

Every call is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-phone-mcp-<date>.jsonl`, one JSON object per line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the identifier of each call touched and its date and kind of call in words as its name (for example `phone call, 2026-08-12 09:30`), how many there were, the outcome, the kind of error and the duration. It never holds a number, an address, a stored name, an argument value or a result. stderr carries only the event, the tool, the kind of error and the duration.

## Known limits

- **Run:** the unit tests, including a call history database invented in a temporary directory with the same tables and columns as the real one, and the signed binary over stdin for `initialize`, `tools/list` and refused calls.
- **Not run:** reading the real call history, which waits for the access above, and what the real database holds under the columns whose meaning is not clear.

- **The history reaches back only as far as the system keeps it.** `phone_status` reports the oldest call; nothing older exists on this Mac.
- **The schema is Apple's private Core Data model.** It is checked with `PRAGMA table_info` on every call; a missing load-bearing column fails with a message naming it rather than answering with an empty history. The join table's column names embed Core Data entity numbers, which a model change would renumber.
- **Only columns with a clear meaning are returned.** The history keeps more (disconnect cause, handle types, junk and trust scores, screening and extension columns, FaceTime byte counts, conversation UUIDs): their meaning is not documented, so they are left out rather than guessed.
- **The meaning of a column is inferred from its name and from observation.** `ZANSWERED` is 0 on every outgoing call, so whether an outgoing call connected is not recorded; a `ZDURATION` above zero is the only sign.
- **Access to the folder cannot be requested from here.** There is no dialog and no Info.plist key for it; the only honest thing a server can do is detect the failure and name the fix.

## Development

```bash
swift build
swift test
```

The suite runs against in-memory doubles and against a database it invents in a temporary directory with the same tables and columns as the real one — including rows left only in the write-ahead log. No test opens the real call history. See `CLAUDE.md`.

## Licence

MIT.
