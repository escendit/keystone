# Licence allow-list

The licence allow-list for every Escendit repository. [`allow-list.txt`](allow-list.txt) is the
only definition. This page shows the same list for people, and CI fails when the two disagree.

## How repositories use it

- A repository vendors `licenses/allow-list.txt`, `licenses/spdx-ids.txt`, and
  `scripts/check-license-list.sh` at a pinned keystone commit, and reviews every bump of that
  pin.
- Licence checkers that can read the list when they run take it from
  `bash scripts/check-license-list.sh --list`, one licence per line:
  - `any <licence>`: allowed for any dependency;
  - `unmodified <licence>`: allowed for dependencies used unmodified;
  - `data <licence> <package>...`: allowed for the named data packages only.
- Configuration that has to keep its own copy, such as `deny.toml` for `cargo deny` or a table
  in a review checklist, is checked against the list:

  ```sh
  bash scripts/check-license-list.sh \
    --markdown <file> "<heading above the table>" \
    --deny-toml deny.toml
  ```

## Allow-list

| Licence | Allowed for |
|---|---|
| `MIT` | Any dependency |
| `Apache-2.0` | Any dependency |
| `BSD-2-Clause` | Any dependency |
| `BSD-3-Clause` | Any dependency |
| `ISC` | Any dependency |
| `Unicode-3.0` | Any dependency |
| `0BSD` | Any dependency |
| `BlueOak-1.0.0` | Any dependency |
| `Zlib` | Any dependency |
| `BSL-1.0` | Any dependency. The Boost licence, not the Business Source License `BUSL-1.1` |
| `PostgreSQL` | Any dependency |
| `MPL-2.0` | Unmodified dependencies only: taken from the registry as published, never vendored, copied, or patched (no Cargo `[patch]`, no `pnpm patch`). A patched copy needs maintainer approval. A shipped artifact that contains it names it in its SBOM |
| `CC-BY-4.0` | Data packages only: `caniuse-lite` |
| `CDLA-Permissive-2.0` | Data packages only: `webpki-roots` |

## SPDX identifiers

Every licence in the list has to be a current SPDX identifier. `scripts/check-license-list.sh`
rejects one that SPDX doesn't list, or has deprecated (such as `GPL-2.0`, replaced by
`GPL-2.0-only` and `GPL-2.0-or-later`).

- The identifiers come from the SPDX License List,
  [`spdx/license-list-data`](https://github.com/spdx/license-list-data), pinned to a release tag
  and its commit SHA in [`spdx.lock.json`](spdx.lock.json).
- [`spdx-ids.txt`](spdx-ids.txt) holds the identifiers of that release, one per line, with
  `deprecated` after the ones SPDX replaced. Only identifiers are copied, never licence texts.
  Don't edit it: `scripts/sync-spdx-ids.sh` generates it.
- Renovate bumps the pin, and every bump is reviewed, never auto-merged. After a bump, run
  `bash scripts/sync-spdx-ids.sh` and commit `spdx-ids.txt`. Until then, CI fails:
  `bash scripts/sync-spdx-ids.sh --check` compares the file with the pinned release, and checks
  that the tag still points at the pinned SHA.

## Rules

- **Expressions:** `A OR B` is allowed when one side is allowed. `A AND B` only when every part
  is allowed for that package.
- **Everything else needs maintainer approval:** copyleft (GPL, AGPL, LGPL), source-available
  licences (`BUSL-1.1`, SSPL, the Elastic License, the Functional Source License), and any
  licence not listed here. The approval names the package and its use.
- **`cargo deny`:** `[licenses] allow` holds exactly the `any` and `unmodified` licences. Each
  `[[licenses.exceptions]]` entry (with `crate` or `name`) only allows a data licence for a
  package the list names for it. Any other `[licenses]` key that could allow licences outside
  the list, such as `allow-osi-fsf-free`, `copyleft`, or `default`, fails the check.
  `[licenses.private]` and `[[licenses.clarify]]` are accepted, and review checks every clarify
  entry. `cargo deny` can't see whether a crate is modified, so review checks the `MPL-2.0`
  condition.

## Changing the list

- The keystone maintainers approve every change, in its pull request here.
- Adding or removing a licence, or changing its condition, needs an ADR in the repository that
  asks for it first. The pull request links that ADR. ADRs stay local to each repository.
- Adding a data package needs only the keystone maintainers' approval, and it has to be data,
  not code.
- Change `allow-list.txt` and the table above in the same pull request.

Decided in escendit/platform ADR 0009 (the licences) and ADR 0010 (this location).
