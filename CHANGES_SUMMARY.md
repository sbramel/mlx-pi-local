# Configuration Portability Update

## Summary

Fixed hardcoded user paths (`/Users/sbramel/`) throughout the mlx-pi-local installer to use dynamic home directory references. The installer is now portable across any user on any Apple Silicon Mac.

## Changes Made

### 1. `setup-mlx-pi.sh` - Main Installation Script
- **Added**: Automatic path substitution using `sed` to replace `{{HOME}}` placeholders
- **Added**: Dynamic launchd plist generation instead of static file copying
- **Removed**: Manual editing warnings for different usernames
- **Improved**: Clear output messages showing paths being configured

### 2. `pi/models.json` - Model Registry
- **Changed**: 4 model path entries from `/Users/sbramel/models/` to `{{HOME}}/models/`
  - `qwen3.6-35b-abliterated`
  - `supergemma4-26b`
  - `qwen3.8-27b-pi-adapted`
  - `flint-40b-abliterated`

### 3. `pi/extensions/model-router.ts` - Model Routing Logic
- **Changed**: MODELS constant paths from `/Users/sbramel/models/` to `{{HOME}}/models/`
- **Updated**: PLIST_PATH to use `process.env.HOME` set by launchd
- **Simplified**: Removed fallback to hardcoded username

### 4. `launchd/local.mlx.server.plist` - Launchd Configuration
- **Status**: Now obsolete - generated dynamically by setup script
- **Kept**: In repository for reference only
- **New**: Generated fresh each install with correct user's HOME directory

## How It Works

### Installation Flow

```
1. User clones repository
   $ git clone https://github.com/earendil-works/mlx-pi-local
   $ cd mlx-pi-local

2. User runs setup script
   $ zsh setup-mlx-pi.sh

3. Script automatically:
   - Detects user's $HOME directory
   - Copies config files from repo
   - Replaces {{HOME}} placeholders with actual path
   - Generates launchd plist with correct paths
   - Sets HOME environment variable for launchd
   - Starts the service

4. Result: All paths are automatically correct!
```

## Benefits

1. **Portability**: Works for any username without modifications
2. **Automation**: Zero manual configuration steps needed
3. **Safety**: sed replacement is predictable and reversible
4. **Clarity**: {{HOME}} is obvious and easily searchable
5. **Maintainability**: Single source of truth for paths

## Verification

### Check placeholders in repo
```bash
grep -r "{{HOME}}" ~/git/mlx-pi-local/pi/
```
Should find 8 occurrences (4 in models.json, 4 in model-router.ts)

### Check no hardcoded user paths
```bash
grep -r "sbramel" ~/git/mlx-pi-local/{setup-mlx-pi.sh,pi/,launchd/}
```
Should find nothing (all replaced)

## Files Modified

- setup-mlx-pi.sh              (dynamic generation, +61 -23)
- pi/models.json               (placeholders, +4 -4)
- pi/extensions/model-router.ts (placeholders + env, +5 -5)
- INSTALLER_NOTES.md           (documentation, new file)

**Total**: 4 files changed, 64 insertions(+), 23 deletions(-)
