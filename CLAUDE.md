# Repository rules

- This repository is PUBLIC. Never commit personal data: names, usernames, emails, machine names, local paths
  (such as `C:\Users\<name>\...`), IP addresses, keys, tokens, screenshots with personal information, or
  anyone's personal configuration. Check every diff for this before committing.
- Everything in the repository is in English: code, comments, docs and commit messages.
- Never copy code, icons, fonts or other assets from third-party apps. Write features from scratch. Third-party
  tools are only installed through their official winget packages and are listed with their license in the
  README.
- No Apple assets (icons, wallpapers, SF fonts, cursors).
- Every window looks like the rest of win-macnifier (`ui/Theme.xaml`, `ui/Glass.ps1`), buttons included. Confirmations,
  notices and errors use `Show-MacDialog`, never the standard Windows message box.
- Branches: every change is committed and pushed to `dev`. `main` only receives `dev` (fast-forward merge)
  after the maintainer has tested it and said it can go. A big new feature may get its own branch from `dev`,
  which merges back into `dev`, never straight into `main`.
- Keep `PROJECT-DOSSIER.md` short and current; record new decisions there after relevant work.
- Windows-only code cannot be run in the cloud container: say clearly what was not tested on Windows.
