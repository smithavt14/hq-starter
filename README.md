# HQ

HQ is a personal memory system for AI agents. Version 2 is a playbook you hand your own agent, and the agent builds you a cloud HQ. A cloud HQ is a Postgres database behind a remote MCP connector, deployed on your own accounts. Every client you use (Claude Code, claude.ai on the web, desktop and phone, other agents and scheduled jobs) reads and writes it through the same tools, so a question you ask on your phone is answered from what you decided on your laptop yesterday.

This repository holds the playbook, the default spec, a few short examples and the gotchas from building one. Your agent builds every part on accounts you create and own, and you run it.

**Looking for the local, file-based HQ?** That is version 1, a folder of markdown and JSON files in a git repo with a small command-line tool. It still works and is the simpler choice if you only use one agent on one machine. Get it at the [v1.0.0 tag](https://github.com/smithavt14/hq-starter/tree/v1.0.0).

## Contents

1. [Why a store behind a connector](#why-a-store-behind-a-connector)
2. [Quick start](#quick-start)
3. [What it costs](#what-it-costs)
4. [How it works](#how-it-works)
5. [What is in this repository](#what-is-in-this-repository)
6. [Honest caveats](#honest-caveats)

## Why a store behind a connector

A file-based HQ works well while every session runs on the machine that holds the files. It stops working the moment you use a second client. The claude.ai apps cannot read a folder on your laptop, a scheduled job in the cloud has no checkout, and two sessions writing the same file need a sync step that eventually conflicts. The v1 HQ handled this with git, hooks and discipline, and the discipline is where it broke. An audit found five operating rules being broken at once, each one a sentence in a manual that every session had to remember.

A store behind a connector changes three things.

- **Every client gets the same memory.** The connector is a URL. Claude Code, claude.ai, the phone app and a scheduled routine all sign in to it and call the same tools, so every client reads and writes one copy of the truth.
- **Rules hold everywhere.** The connector and the database enforce the rules, so a session that never read the manual still cannot add a task without a finish line, delete a fact, or overwrite a page someone else just edited. When a write breaks a rule, the refusal says which rule and how to fix the call.
- **Every write can be undone.** Each write is recorded with who made it and the full before and after of every row, and `undo_writes` reverses it. That is what makes it safe to let agents write freely.

The cost is that you now run a small web service. The playbook keeps that small, with one database, one serverless app, free tiers to start, and migrations that only run from CI.

## Quick start

You need an AI coding agent that can run commands and open a browser for sign-ins, such as Claude Code. You will create accounts with a database host (Supabase by default), a serverless host (Vercel by default), GitHub, and Google or GitHub for sign-in. The agent does the rest and tells you when it needs your hands.

1. Open Claude Code (or your agent) in an empty folder where it may create a new project.
2. Paste this prompt.

   > Build me a cloud HQ, a Postgres store behind a remote MCP connector, deployed on my own accounts, that all my AI clients read and write through tools. The playbook is the repo at https://github.com/smithavt14/hq-starter. Fetch and read https://raw.githubusercontent.com/smithavt14/hq-starter/main/AGENTS.md and follow it stage by stage, reading spec/, examples/ and gotchas.md from the same repo as it says. Interview me first, ask me only for what needs my hands or my decision, never ask me to paste a secret into this chat, and run each stage's check before moving on.

3. Answer the interview. It is short and covers your name, what you are working on, which clients you use, whether you want a private journal, and the defaults for hosting and cost.
4. Create the accounts the agent asks for, at the pages it names, and approve the sign-ins.
5. When it finishes, it hands you a build log, `BUILD.md`, in your new connector repository. Open a fresh conversation in claude.ai and ask "What is on my plate today?"

The build runs in stages, each ending in a check the agent runs itself, and the build log lets the agent stop and resume across sessions.

## What it costs

Prices were read from the providers' pages on 2026-12-13. Check them before you rely on them.

| Part | Free tier | Paid tier, when you need it |
|---|---|---|
| Supabase (Postgres, pgvector, embeddings, file storage) | 500 MB database, 1 GB files, 5 GB egress a month. Backups are not included, and a project with no activity for a week is paused | Pro at $25 a month adds 8 GB of disk, 250 GB egress and daily backups kept 7 days |
| Vercel (the connector) | Hobby is free for personal, non-commercial use. Scheduled jobs run at most once a day | Pro at $20 a month allows schedules down to once a minute |
| Google or GitHub sign-in | Free | |
| GitHub (code, CI, the backup export) | Free private repositories, within the monthly Actions minutes | |
| Embeddings | Supabase's built-in gte-small model runs inside its Edge Functions, covered by the free invocations | |

A text-only HQ for one person fits the free tiers. File uploads and the wish for host-side backups are what usually push it to a paid database plan. On the free plan the hourly export to a private repository is your backup, and the playbook builds it either way.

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
| [AGENTS.md](AGENTS.md) | The build, in thirteen stages, each with a check. Your agent follows it |
| [spec/](spec/README.md) | The default spec: data model, tool contract, access, write rules, op log and undo, search, operations. It marks which parts are core and which are optional layers |
| [examples/](examples/README.md) | Short example files written for this repo: the SQL schema with a check script, one tool handler in TypeScript, a sample `start` answer, a sample session-wrap skill |
| [gotchas.md](gotchas.md) | What went wrong while building the HQ this repo distills, why, and the rule that came out of each |

The examples are deliberately partial. Your agent builds the connector from the spec, and the examples show the parts that are easiest to get wrong.

## Honest caveats

- This is a personal tool, written down for anyone who wants one. It comes as is, without support or a roadmap.
- **It distills one cloud HQ that has run every day since late November 2026.** The lessons are current as of December 2026, and the platforms move fast. Check the dates on prices, limits and client behaviour.
- You run a web service on your own accounts. That means watching usage now and then, rotating a secret if one leaks, and upgrading a plan when you outgrow a free tier.
- Your data sits with the hosts you choose. The connector seals the optional journal so the database never holds its plaintext, and sign-in, row-level security and the hosts' own security protect everything else. Treat the hosts as able to read it.
- The playbook is opinionated (PARA entities, done lines on tasks, supersede instead of delete, drafts before anything external). Fork it and change the spec if you want something else. The connector enforces whatever rules you write into it.
