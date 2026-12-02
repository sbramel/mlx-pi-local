# Git Commit Guide - Installer Portability Update

## What to Commit

```bash
git add setup-mlx-pi.sh
git add pi/models.json
git add pi/extensions/model-router.ts
git add INSTALLER_NOTES.md
git add CHANGES_SUMMARY.md
```

## Commit Message Suggestion

```
Refactor installer for portable configuration

- Replace hardcoded /Users/sbramel paths with {{HOME}} placeholders
- Automate path substitution in setup-mlx-pi.sh using sed
- Generate launchd plist dynamically instead of copying static file
- Remove manual editing requirement for different usernames
- Add comprehensive documentation (INSTALLER_NOTES.md, CHANGES_SUMMARY.md)

Changes:
- setup-mlx-pi.sh: +61 -23 (dynamic generation + substitution)
- pi/models.json: +4 -4 (placeholder paths)
- pi/extensions/model-router.ts: +5 -5 (placeholder paths + env usage)
- launchd/local.mlx.server.plist: kept for reference, now unused

The installer now works seamlessly for any macOS user without manual
configuration. All paths are automatically resolved at install time.
```

## About launchd/local.mlx.server.plist

This file has minimal changes and is now obsolete (generated at runtime).
You can either:
1. Keep it for reference - no harm done
2. Delete it and remove from git - cleaner repo
3. Add a note that it's deprecated

Recommendation: Keep it for now with a comment in the file.

## Verify Before Committing

```bash
# Check no hardcoded user paths remain
grep -r "sbramel" setup-mlx-pi.sh pi/

# Check placeholders are in place
grep -r "{{HOME}}" pi/

# Review the actual diff
git diff setup-mlx-pi.sh
git diff pi/models.json
git diff pi/extensions/model-router.ts

# Check new files
git status -s | grep "??"
```

All should look good! ✅
