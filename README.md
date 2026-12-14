# HQ

HQ gives your AI assistant a memory that lives on your own accounts. When Claude writes something down in one app, every other app you use can read it, on any device, next week and next month.

To get HQ, you hand this repository (a project folder on GitHub) to Claude Code, and it builds your HQ on accounts you create and own. Claude Code is the version of Claude that can run programs on your computer. For personal use, every part of HQ runs on a free plan.

## A day with it

In the morning, at your laptop, you tell Claude that you've decided to push the product launch to March because the supplier slipped. Claude writes the decision down, with the reason.

At lunch, on your phone, you ask "What's on my plate this week?" The answer already knows the launch moved, and why.

In the evening, Claude files a task under the wrong project. You say "undo that," and it's gone.

Every app reads and writes the same memory, and any change can be taken back.

## How it differs from Claude's own memory

Claude's built-in memory and Projects live inside Claude's own apps. HQ is a database of yours that you can read, export and undo. It holds tasks with due dates, people, projects and decisions with their reasons, and it follows rules you set. The same connector also reaches Claude Code, scheduled jobs such as the backup, and other assistants that support custom connectors.

## What you get

- **One memory for all your Claude apps.** Claude Code on your computer and claude.ai on the web, the desktop app and your phone all read and write the same place. Scheduled jobs, such as the hourly backup, use it too.
- **Claude writes things down as you go.** At the start of every conversation, HQ gives Claude a short set of instructions, and they tell it to save decisions, facts and tasks as they come up. You can also say "remember this" at any time, and "wrap up" at the end of a conversation saves where you got to.
- **A memory that keeps its own rules.** A task always says what "done" looks like. A fact is replaced rather than deleted, so its history stays. When two apps edit the same page at once, HQ makes the second one read the latest version first. When an app breaks a rule, HQ refuses the change and says how to fix it.
- **Every change can be undone.** HQ records who changed what and exactly how, so you can ask Claude to undo a wrong change.
- **Your data stays on your accounts.** The database, the connector and the backups all run on accounts in your name. Every hour, a copy goes to a private GitHub repository of yours.

![Your AI apps sign in to your connector, which is the one door to your memory. The memory is backed up every hour to a private GitHub repository. Each part runs on an account of yours.](docs/images/how-it-fits.svg)

The connector in the picture is a small web service of yours that sits between your apps and your memory. It checks who is asking and whether a change follows the rules. Only you can sign in, unless you later invite someone to share a project.

## Is it for you?

It is a good fit if you use Claude in more than one place (say, Claude Code at your desk and the Claude app on your phone) and you're tired of repeating yourself.

You will need these.

- **A paid Claude plan.** Claude Code needs Pro or higher (see [Claude's pricing](https://claude.com/pricing)), and it runs on a Mac, Windows or Linux computer.
- **A few minutes at a time.** During the build, the agent stops now and then for you to create a free account or approve a sign-in.
- **Some comfort with letting Claude Code run commands on your computer.** You don't need to read or write code yourself. If you have never used Claude Code, a technical friend beside you for the first hour helps.

Other assistants can use HQ if they let you add a custom MCP connector, which is the kind of connector HQ is. ChatGPT offers this on some plans. This playbook has only been built and tested with Claude, so check your assistant's current help pages before you count on it.

You run HQ yourself, on your own accounts, and it comes as is, without support. If you only use Claude Code on one computer, the simpler [version 1](https://github.com/smithavt14/hq-starter/tree/v1.0.0) keeps your memory in a folder of files on that computer.

## How to set it up

1. Open Claude Code in an empty folder.
2. Paste in this prompt. It is written for the agent, so you don't need to understand every word of it.

   > Build me a cloud HQ, a Postgres store behind a remote MCP connector, deployed on my own accounts, that all my AI clients read and write through tools. The playbook is the repo at https://github.com/smithavt14/hq-starter. Fetch and read https://raw.githubusercontent.com/smithavt14/hq-starter/main/AGENTS.md and follow it stage by stage, reading spec/, examples/ and gotchas.md from the same repo as it says. Interview me first, ask me only for what needs my hands or my decision, never ask me to paste a secret into this chat, and run each stage's check before moving on.

3. Answer the agent's questions. It asks what to call you, what you're working on, which Claude apps you use, and whether you want a private journal.
4. Create the accounts it asks for and approve the sign-ins. It tells you exactly which page to open each time.
5. When it's done, open a new conversation in claude.ai and ask "What's on my plate today?"

The agent does the rest, and it runs a test at the end of each stage before it moves on. Its part of the build is long and can run over more than one sitting. It keeps a log of where it got to, so if it stops partway, or your computer restarts, you open Claude Code in the same folder and ask it to carry on. [What you will be asked](docs/what-you-will-be-asked.md) lists every point where it needs you, so you know each ask before it comes.

## What it costs

| Part | What it does | Free plan | When you would pay |
|---|---|---|---|
| Claude | Your assistant | | A paid plan, which Claude Code needs |
| Supabase | Holds your memory | Free up to 500 MB of data and 1 GB of files | $25 a month, if you store many files or want Supabase's own daily backups |
| Vercel | Runs your connector | Free for personal, non-commercial use | $20 a month, if you use HQ for your business |
| GitHub | Holds the code and your hourly backup | Free | |
| Google or GitHub sign-in | Checks it's you | Free | |

For personal use, a memory made of text stays on the free plans for a long time. Vercel's free plan excludes commercial use, so if HQ supports your business, plan on Vercel's $20 a month from the start.

The free database plan has two limits worth knowing. It has no backups of its own, so the hourly copy to GitHub is your backup. Supabase also pauses a free project after a week with no use. Daily use keeps it awake, and if it does pause, your apps get an error until you press restore in Supabase's dashboard.

Prices were read from the providers' pages on 2026-12-13, so check them before you rely on them.

## Good to know

- **It is new.** The HQ this playbook comes from has run every day only since late November 2026, so expect rough edges. AI apps and hosting services also change fast, so check the dates on prices and limits.
- **You run a small web service.** After setup, the jobs you might have are replacing a password if one ever leaks, moving to a paid plan if you outgrow a free one, and approving a sign-in when you add a new app.
- **The hosts can see your data.** Your memory sits with Supabase and Vercel under your accounts, protected by sign-in and the database's own access rules. Treat those companies as able to read it. If your contracts limit where client information may go, check them before you put client details in. The optional journal is encrypted before it reaches the database, so the database holds only a sealed copy.
- **It has opinions.** HQ files your world into projects, ongoing areas of your life, reference material and an archive. It gives every task a finish line, and it drafts every email or post for your yes before anything goes out. If you want different rules, copy this repository into your own GitHub account (a "fork") and change them.

## For developers

[How it works](docs/how-it-works.md) explains the design in technical terms (OAuth 2.1, MCP over Streamable HTTP, row-level security, the change log behind undo, blended search). The rest of the repository is written for the agent that does the build.

| Path | What it is |
|---|---|
| [AGENTS.md](AGENTS.md) | The build order, stage by stage, each with a check the agent runs |
| [spec/](spec/README.md) | The rules the build follows, covering the data model, the tools, access, write rules, undo, search and operations |
| [examples/](examples/README.md) | Short, working examples of the parts easiest to get wrong |
| [gotchas.md](gotchas.md) | What went wrong building the original, and the rule that came out of each mistake |
