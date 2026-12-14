# How it works

This page is for developers who want to see what the agent builds before they hand it the playbook. The [README](../README.md) is the plain-language version. The build order is [AGENTS.md](../AGENTS.md), and the rules it builds to are in [spec/](../spec/README.md).

In one sentence, a cloud HQ is a Postgres database behind a remote MCP connector, deployed on the owner's own accounts, that every AI client reads and writes through the same tools.

## Why a store behind a connector

A file-based HQ works well while every session runs on the machine that holds the files. It stops working the moment you use a second client. The claude.ai apps cannot read a folder on your laptop, a scheduled job in the cloud has no checkout, and two sessions writing the same file need a sync step that eventually conflicts. The v1 HQ handled this with git, hooks and discipline, and the discipline is where it broke. An audit found five operating rules being broken at once, each one a sentence in a manual that every session had to remember.

A store behind a connector changes three things.

- **Every client gets the same memory.** The connector is a URL. Claude Code, claude.ai, the phone app and a scheduled routine all sign in to it and call the same tools, so every client reads and writes one copy of the truth.
- **Rules hold everywhere.** The connector and the database enforce the rules, so a session that never read the manual still cannot add a task without a finish line, delete a fact, or overwrite a page someone else just edited. When a write breaks a rule, the refusal says which rule and how to fix the call.
- **Every write can be undone.** Each write is recorded with who made it and the full before and after of every row, and `undo_writes` reverses it. That is what makes it safe to let agents write freely.

The cost is that you now run a small web service. The playbook keeps that small, with one database, one serverless app, free tiers to start, and migrations that only run from CI.

## How it works

```
 Claude Code     claude.ai (web, desktop, phone)     other agents     scheduled jobs
      \                     |                            |                /
       \____________________|____________________________|_______________/
                                        |
                          OAuth 2.1 sign-in, one grant each
                                        |
                        the connector (MCP over Streamable HTTP)
                start, reads, writes with refusals, search, undo_writes
                                        |
                  Postgres: tables, row-level security, the op log
                                        |
                  hourly export to a private git repository (backup)
```

- **Sign-in.** The connector is its own OAuth 2.1 server. A client registers itself, you sign in with Google or GitHub, and only invited addresses get in. Each client gets its own grant with its own scopes (`read`, `write`, and optionally `journal`), and every call is recorded against it.
- **`start`.** Every conversation begins with `start`, which returns today's date in your time zone, the short rules for calling the tools, your profile, the agent's voice, the last three days of memory and counts of what is due and owed. A client that skips it gets it anyway on its first tool call.
- **Four kinds of memory.** Entities and facts are what is true about the people, projects and areas in your life. Daily memory is the timeline. Documents hold plans, strategy pages, transcripts and the manual itself, with every version kept. Tasks hold work that waits on you or on time, each with a done line a third party could check.
- **Writes with rules.** Each record kind has one tool with an `action`. Every rule that can live in the database does (every task has a done line, and content is never deleted). The rest live in the connector. A refusal names the rule and the fix, so the agent corrects its call.
- **The op log and undo.** A trigger records the before and after of every changed row with the grant and tool that changed it. `undo_writes` reverses whole transactions, newest first, and refuses when a later change would be lost.
- **Search.** Full-text search and vector search run together and are blended by rank, with the current version of a living page ranked above its drafts.
- **Skills.** Recurring routines (a session wrap, a morning brief) are skills that do their work through the connector's tools, so they behave the same in every client.

## What is in this repository

| Path | For |
|---|---|
| [AGENTS.md](../AGENTS.md) | The build, in thirteen stages, each with a check. Your agent follows it |
| [spec/](../spec/README.md) | The default spec: data model, tool contract, access, write rules, op log and undo, search, operations. It marks which parts are core and which are optional layers |
| [examples/](../examples/README.md) | Short example files written for this repo: the SQL schema with a check script, one tool handler in TypeScript, a sample `start` answer, a sample session-wrap skill |
| [gotchas.md](../gotchas.md) | What went wrong while building the HQ this repo distills, why, and the rule that came out of each |

The examples are deliberately partial. Your agent builds the connector from the spec, and the examples show the parts that are easiest to get wrong.
