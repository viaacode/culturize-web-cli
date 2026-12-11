# culturize-web-cli

`culturize-web.sh` is a small command line tool for a [culturize-web](https://github.com/viaacode/culturize-web) instance. It does what the dashboard cannot: point an existing PURI to another URL, and enable or disable PURIs with a check afterwards, one at a time or a whole list from a CSV file.

For searching, exporting, request logs and deleting records, use the dashboard.

## What it does

- **Show** a PURI: its target URL, whether it is enabled, and where it really redirects right now.
- **Point a PURI to another URL**, for example when a page was merged into another one and the old PURI must keep working.
- **Enable or disable** a PURI.
- **Process a list** of PURIs from a CSV file: new target URLs, enable, disable, or a mix.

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
./culturize-web.sh --base https://id.example.org --template list.csv
./culturize-web.sh --base https://id.example.org --file list.csv
```

- Instead of `--base`, you can set `CULTURIZE_BASE`.
- A PURI can be given as `https://<host>/<path>`, `<host>/<path>` or just `<path>`.
- Changes ask for confirmation. Add `--yes` to skip that, for example in scripts.

## Working with a list (CSV)

For more than a few PURIs, put them in a CSV file with three columns:

```
puri,new_target,enabled
id.example.org/1234,https://www.example.org/new-page,
id.example.org/5678,,yes
id.example.org/9012,,no
```

- `puri`: the PURI, with or without `https://`, or only the part after the host.
- `new_target`: the new URL, or empty to keep the current one.
- `enabled`: `yes`, `no`, or empty to keep the current value.
- One line per PURI. Lines starting with `#` are ignored.
- Both `,` and `;` work as separator, so a file saved by Excel works too.

`--template list.csv` (or menu option 6) writes such a file with examples, ready to fill in.

What happens with `--file` (or menu option 5):

1. The whole file is checked first. Any mistake (an invalid URL, an unknown PURI, a PURI twice) is reported with its line number, and nothing is changed.
2. The script shows every change it will make and asks once for confirmation.
3. It applies the changes one by one and checks each PURI afterwards.
4. It writes an undo file next to your list (`list-undo-<date>.csv`) with the old values. Running the script with that file reverses everything.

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
