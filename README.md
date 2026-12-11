# culturize-web-cli

`culturize-web.sh` is a small command line tool for a [culturize-web](https://github.com/viaacode/culturize-web) instance. It does the two things the dashboard cannot: point an existing PURI to another URL, and enable or disable a PURI with a check afterwards.

For searching, exporting, request logs and deleting records, use the dashboard.

## What it does

- **Show** a PURI: its target URL, whether it is enabled, and where it really redirects right now.
- **Point a PURI to another URL**, for example when a page was merged into another one and the old PURI must keep working.
- **Enable or disable** a PURI.

Every change first shows the current state and what will change, asks for confirmation, then requests the PURI itself to check that it behaves as asked. It also prints the old values, so you can undo the change.

## Requirements

- bash 3.2 or later (the default bash on macOS works)
- `curl` and `jq` (macOS: `brew install jq`; Debian/Ubuntu: `apt install jq`)
- The API key of the instance (the `Culturize-Key`)

## Assumptions about the instance

The script expects a standard culturize-web install:

- API under `https://<host>/api/`: `GET /api/info`, `GET /api/record?search=...`, `PUT /api/record`
- Authentication with the `Culturize-Key` header
- PURIs are stored without scheme, as `<host>/<path>`, and redirect from `https://<host>/<path>`
- A disabled PURI answers 404

## Usage

Interactive menu:

```
./culturize-web.sh --base https://id.example.org
```

Command line:

```
./culturize-web.sh --base https://id.example.org --show <PURI>
./culturize-web.sh --base https://id.example.org --update-target <PURI> https://new.example.org/page
./culturize-web.sh --base https://id.example.org --enable <PURI>
./culturize-web.sh --base https://id.example.org --disable <PURI>
```

- Instead of `--base`, you can set `CULTURIZE_BASE`.
- A PURI can be given as `https://<host>/<path>`, `<host>/<path>` or just `<path>`.
- Changes ask for confirmation. Add `--yes` to skip that, for example in scripts.

## The key

The script looks for the key in this order:

1. the environment variable `CULTURIZE_KEY`
2. the file `~/.config/culturize/<host>.key`
3. a hidden prompt; after a successful check, it offers to save the key in that file (readable only by your user)

There is deliberately no `--key` option: a key on the command line ends up in your shell history.

## Test first

If you have a test instance, try every change there first:

```
./culturize-web.sh --base https://id-test.example.org
```

## Note on synchronisation

If another system keeps your PURIs in sync (for example a nightly sync from a CMS), it may overwrite a manual change. Check the PURI again with `--show` the day after.
