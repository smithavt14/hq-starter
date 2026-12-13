# Access

The connector is its own OAuth 2.1 authorization server. A client discovers it, registers itself, sends the person through sign-in, and gets a token that names one grant. Every read and write after that runs as that grant, and row-level security decides what it may touch.

## Principals

| Kind | Who | Default scopes |
|---|---|---|
| `owner` | The one person the HQ belongs to. The schema allows exactly one | `read`, `write`, plus `journal` when the owner asks for it at sign-in |
| `member` | Someone invited into one or more spaces (optional layer) | `read`, and `write` only in spaces where their membership says `writer` |
| `service` | An unattended job, such as the backup export or a nightly routine | Only what the job needs. Never `journal` |

Each person who signs in becomes their own principal, so every grant, read and write names a person, never a shared account.

## Sign-in

The flow follows the MCP authorization specification (protocol revision 2025-11-25) and the RFCs it cites.

1. A client calls the MCP endpoint with no token and gets `401` with a `WWW-Authenticate` header that points at the protected-resource metadata (RFC 9728).
2. The client reads `/.well-known/oauth-protected-resource` and then `/.well-known/oauth-authorization-server` (RFC 8414), which names the registration, authorization and token endpoints.
3. The client registers itself at the registration endpoint (dynamic client registration, RFC 7591). Some clients can instead identify themselves with a client ID metadata document, which the 2025-11-25 revision allows; support it when the clients you use offer it.
4. The client sends the person to `/oauth/authorize` with PKCE (S256, RFC 7636) and the `resource` parameter (RFC 8707).
5. The connector signs the person in through an identity provider (Google or GitHub OpenID Connect) and checks the address against `invites`. An address with no live invite is refused, and no principal is created for it.
6. The person approves the grant and its scopes on the connector's own page. The page shows the client's name, its redirect host and each scope in plain words.
7. The client exchanges the code at the token endpoint and gets an access token (one hour) and a refresh token.

## Tokens

- **Stored as hashes.** Codes, access tokens and refresh tokens are kept only as SHA-256 hashes. A database dump never yields a working token.
- **Refresh tokens rotate.** Each exchange returns a new refresh token. The one just presented works once more, for a client that crashed after the token endpoint answered and before it saved the new one. Any retired token presented again means two holders, so the grant is revoked.
- **Registration has limits.** A registration with no grant after 24 hours is deleted. An identical registration inside that time reuses the existing client. Cap the number of unused registrations per caller address and overall, and store the address only as a keyed hash.
- **Revocation is a column.** `grants.revoked_at` ends a grant at its next call. Build an owner-only way to revoke a grant (a page or a tool) before the first member or service grant exists.

## Scopes

| Scope | Allows |
|---|---|
| `read` | Every read tool, within the spaces the principal may read |
| `write` | The write tools, within the spaces the principal may write. The write tools are listed only to grants that carry it |
| `journal` | `get_journal` and `write_journal`, for the owner only. A grant with `journal` always carries `read` |

A tool the grant cannot use is left out of `tools/list` for that grant, so a member's client never sees the journal tools at all.

## Spaces and members (optional layer)

A member is invited by address with kind `member`, signs in like the owner, and gets memberships in one or more spaces as `reader` or `writer`. Row-level security reads the grant once per statement (`hq.readable_spaces()` and `hq.writable_spaces()` in the example schema), so a member's search, lists and writes see exactly their spaces. The journal, the call log and the op log are never visible to a member.

Test isolation with code, not by reading policies. operations.md asks for a suite that signs in as a member and calls every listed tool with arguments aimed at the owner's rows, and checks that nothing outside the member's spaces comes back or changes.

## The journal (optional layer)

- **Sealed at rest.** The connector encrypts each entry with AES-256-GCM before it reaches Postgres. The key lives in the host's secret store, named by a key id stored with each entry, so the key can rotate. The entry date is the associated data, so a sealed entry cannot be moved to another date.
- **Owner only.** Only an owner grant with the `journal` scope reads or writes it. Member and service grants never do, whatever scopes they hold.
- **Audited.** Every journal read writes a row to `journal_reads` in the same transaction, so a read whose audit row cannot be written returns nothing.
- **Kept apart.** Search, `find`, exports and embeddings never read the journal. The manual tells agents that nothing read from the journal goes into a task, a fact, a draft or anything external.
- **The key has an offline copy.** Write the key down somewhere offline the owner trusts during setup. Once the store holds the only copy of the journal, a lost key loses it.

## Service grants

A scheduled job (the export, a nightly routine, a dispatch poller) has its own principal of kind `service` and its own grant. It cannot sign in with an identity provider, so the owner creates it. The owner signs in through the normal flow from the job's client, and the approval page offers "for an unattended job" with a name for the job. Choosing it creates the service principal and attaches the grant to it, so the job's calls never run as the owner. A job grant carries only the scopes its job needs, its token lives in the job host's secret store, and its calls are attributed to it in `calls` and `changes`. Never reuse a job's credential for anything else, and never give an agent session a job's credential to "just check something".

## Secrets

| Secret | Lives in | Notes |
|---|---|---|
| The connector's database URL | The connector host's encrypted environment | A login role with no privilege of its own, member of the three tool roles |
| The migration (owner) URL | The CI provider's protected environment, main branch only | Never on a laptop after the first migration from CI succeeds |
| The identity provider's client secret | The connector host's encrypted environment | |
| The session HMAC secret | The connector host's encrypted environment | Keys `session_starts` and the call log's hashes |
| The journal key | The connector host's encrypted environment, plus one offline copy | Losing it loses the journal |
| The embedding endpoint's shared secret | The connector host and the embedding function | |

A secret is never printed, echoed, pasted into a chat, written to a file in a repo or passed on a command line, where shell history and process lists keep it. A script that sets a secret reads it from a prompt or from stdin and sends it straight to the host's CLI.
