# Publishing

Get explicit user permission for each issue or PR (including drafts) on
repos the user doesn't own, each fork push and each fork PR. Tool approval
doesn't count. Before asking to file an issue or PR, show the title and
body. Background jobs prefix the draft with `needs input:`.

Once authorized, run CI for upstream changes in the user's fork.
Target the fork explicitly with `gh ... --repo <fork-owner>/<repo>`;
keep both PR branches there.
If fork CI can't run, ask the user. Never substitute an upstream PR.
