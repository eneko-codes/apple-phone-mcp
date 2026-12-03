<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-phone-mcp icon">
</p>

# apple-phone-mcp

A local MCP server, written in Swift, that gives Claude read-only access to the call
history of the Phone app on this Mac, with names from Contacts. It ships as a Claude
extension.

The Phone app has no framework, no scripting dictionary and no public intent that lists
past calls, so this server reads the database the system keeps them in,
`~/Library/Application Support/CallHistoryDB/CallHistory.storedata`. That is the history
shared with the iPhone signed in to the same Apple Account, not only calls taken on the
Mac. It costs the broadest permission on the Mac, Full Disk Access.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `phone_status` | Checks whether this server can read the call history and Contacts. It lists no calls. |
| `phone_list_calls` | Lists calls from the call history, which is the one shared with the iPhone signed in to the same Apple Account and reaches only as far back as the system keeps. Filters combine with AND. 'from_date' and 'to_date' are both included, and a 'to_date' written as a day covers that whole day. 'missed' means incoming and not answered: a declined call and one that rang out look the same in the history. The history does not record whether an outgoing call was answered. |
| `phone_get_call` | Reads one call by its id, which is a row number of the local database and can change if the system rebuilds it. |

## Install

### Requirements

- macOS 15 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-phone-mcp.mcpb`. Then open `dist/apple-phone-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permissions

**Full Disk Access, for the call history.** This has no Info.plist key and no dialog — a
server cannot ask for it. Call `phone_status`; if the database is unreadable it names the
fix: System Settings → Privacy & Security → Full Disk Access, and the exact binary to add,
which lives at

```
~/Library/Application Support/Claude/Claude Extensions/local.mcpb.eneko-codes.apple-phone-mcp/server/apple-phone-mcp
```

**Contacts, for names.** macOS asks the first time `phone_list_calls` or `phone_get_call` runs. The
grant then lives under System Settings → Privacy & Security → Contacts.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so the
child cannot inherit Claude.app's own permissions — Full Disk Access granted to Claude.app
does not reach this server. To check the Contacts key is embedded:

```bash
otool -P extension/server/apple-phone-mcp | grep NSContactsUsageDescription
```

## Known limits

- **The history reaches back only as far as the system keeps it.** `phone_status` reports
  the oldest call; nothing older exists on this Mac.
- **The schema is Apple's private Core Data model.** It is checked with `PRAGMA table_info`
  on every call; a missing load-bearing column fails with a message naming it rather than
  answering with an empty history. The join table's column names embed Core Data entity
  numbers, which a model change would renumber.
- **Disconnect causes are shown as raw numbers.** Their meaning is not documented.
- **Full Disk Access cannot be requested from here.** There is no dialog and no Info.plist
  key for it; the only honest thing a server can do is detect the failure and name the fix.

## Development

```bash
swift build
swift test
```

The suite runs against in-memory doubles and against a database it invents in a temporary
directory with the same tables and columns as the real one — including rows left only in
the write-ahead log. No test opens the real call history or the real address book. See
`CLAUDE.md`.

## Licence

MIT.
