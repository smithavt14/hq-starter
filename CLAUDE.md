# CLAUDE.md

This repo holds the playbook for building a reader's own cloud **HQ**, a Postgres store behind a remote MCP connector, deployed on the reader's accounts.

If the user asks you to build or set up their HQ, read **[AGENTS.md](AGENTS.md)** and follow it stage by stage. It points you to `spec/`, `examples/` and `gotchas.md` as it goes.

This repo is the instructions, not the HQ. You build the user's connector in a new private repository of theirs, never in this one. The files in `examples/` are examples to adapt, and the spec wins where they differ.

The local, file-based version 1 lives at the `v1.0.0` tag. If the user wants that instead, fetch `AGENTS.md` from `https://raw.githubusercontent.com/smithavt14/hq-starter/v1.0.0/AGENTS.md` and follow it.
