# Repository rules

- This repository is PUBLIC. Never commit personal data: names, usernames, emails, machine names, local paths
  (such as `C:\Users\<name>\...`), IP addresses, keys, tokens, screenshots with personal information, or
  anyone's personal configuration. Check every diff for this before committing.
- Everything in the repository is in English: code, comments, docs and commit messages.
- Never copy code, icons, fonts or other assets from third-party apps. Write features from scratch. Third-party
  tools are only installed through their official winget packages and are listed with their license in the
  README.
- No Apple assets (icons, wallpapers, SF fonts, cursors).
- Commit normal changes directly to `main`. Use a separate branch only for a new feature.
- Keep `PROJECT-DOSSIER.md` short and current; record new decisions there after relevant work.
- Windows-only code cannot be run in the cloud container: say clearly what was not tested on Windows.
