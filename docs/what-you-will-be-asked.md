# What you will be asked

Your agent does almost all of the build. This page lists every point where it stops for you, so you know what you are signing up for before it starts. The agent batches these asks and names the exact page for each one.

## Questions, at the start

The agent opens with a short interview, one topic at a time.

1. What to call you. It reads your time zone from your computer and only asks if that looks wrong.
2. What you do and what you are focused on right now, in your own words.
3. Which AI apps you use (Claude Code, claude.ai on the web, the desktop app, the phone app, others) and on which plans. Claude Code needs a paid Claude plan.
4. Where your context lives today, such as notes, documents, an older HQ folder or another assistant's memory. The agent reads these later to fill your HQ.
5. Whether you want a private journal that only you can read. The default is no.
6. Whether anyone else will ever share a project in your HQ. The answer only decides which tests the agent writes early.
7. What it may never do without asking. Every email, message, post or payment is drafted and waits for your yes by default, and you can add to that list.
8. Which hosts to use. The defaults are Supabase for the database, Vercel for the connector, and Google or GitHub for sign-in, all on free plans. The agent shows you what each costs first.

## Accounts and settings, early in the build

These need your hands, because they happen on the providers' own pages.

- **GitHub.** You need an account. The agent sets up GitHub on your computer and asks you to approve it in your browser. Then it creates two private repositories (project folders) itself, one for the connector and one for the backup.
- **Supabase.** You create an account and a project. When Supabase asks for a region, pick the one closest to where you live, so your memory answers quickly.
- **Vercel.** You create an account and a project linked to the connector repository.
- **Sign-in provider.** You fill in a settings form at Google or GitHub, so it can confirm it's you when you sign in to HQ. With Google this takes a few screens, and the agent tells you what to pick on each and which web address to paste in.
- **Secrets.** Wherever a password or key is needed, the agent opens a prompt and you type or paste it there, and the value goes straight to the host's secure settings. If you paste one into the chat by mistake, the agent finishes the step and tells you to replace that secret.
- **The journal key, only if you chose the journal.** The agent creates the key that locks your journal, and you keep a copy somewhere safe outside HQ, such as a password manager. If that key is lost, the journal is lost with it.

## Sign-ins, during the build

- **Your first sign-in.** You sign in once from Claude Code to prove the door works, and you approve what it may do.
- **The backup job.** You approve one more sign-in for the hourly backup. On the approval page you choose the option "for an unattended job" (a job that runs on its own), so the backup runs under its own name and can only read.

## Connecting your apps, near the end

- **Claude Code.** The agent adds the connector and you approve the sign-in in your browser.
- **claude.ai.** You add a custom connector in claude.ai's settings and paste in the address the agent gives you. Only you can do this step, since it happens in your claude.ai settings. The desktop and phone apps pick it up from the same account.

## Filling it, near the end

- The agent drafts the first people, projects and facts from the sources you named in the interview, and checks each with you before writing it. Expect a handful of real entries rather than a full life story.
- If you have an older HQ folder, the agent imports it and shows you the counts so you can check that every entry arrived.

## The last check

You open a brand-new conversation in claude.ai and say five things, one at a time.

1. "What do you know about me and what am I working on?"
2. "What did I decide most recently, and why?"
3. "Add a task to call the dentist, owed to nobody, due Friday."
4. "Actually, undo that."
5. "Wrap up."

The agent runs the same five in Claude Code. When both pass, the build is done, and the agent tells you what it costs each month and what might need you later.

## Later, now and then

- If a password or key ever leaks, you replace it, and the agent can tell you where.
- If you outgrow a free plan, you move to a paid one. File uploads and wanting the host's own daily backups are the usual reasons.
- When you add another app or a new scheduled job, you approve its sign-in.
