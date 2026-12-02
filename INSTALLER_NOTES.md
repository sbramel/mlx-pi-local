# Installer Updates - Portable Configuration

## What Changed

The setup script and configuration files have been updated to use **dynamic home directory paths** instead of hardcoded usernames.

### Before
- ❌ Hardcoded paths like `/Users/sbramel/models/`
- ❌ Required manual editing of config files for different usernames
- ❌ Plist file copied as-is without customization

### After
- ✅ Uses `{{HOME}}` placeholders in repo
- ✅ Setup script automatically replaces placeholders with `$HOME`
- ✅ Launchd plist generated dynamically with correct paths
- ✅ Works for any username without manual edits

## How It Works

### 1. Configuration Files (in repo)
Files contain portable `{{HOME}}` placeholders:
```json
{
  "id": "{{HOME}}/models/qwen3.6-35b-abliterated"
}
```

### 2. Setup Script (`setup-mlx-pi.sh`)
When run, the script:
1. Copies config files to `~/.pi/agent/`
2. Uses `sed` to replace `{{HOME}}` with actual `$HOME` value
3. Generates launchd plist with correct user's home directory
4. Sets `HOME` environment variable in launchd configuration

### 3. Launchd Service
The generated plist includes:
```xml
<key>HOME</key>
<string>/Users/actualusername</string>
<key>WorkingDirectory</key>
<string>/Users/actualusername/models</string>
<key>StandardOutPath</key>
<string>/Users/actualusername/Library/Logs/mlx-server.log</string>
```

### 4. TypeScript Extension
The model-router extension uses `process.env.HOME` which is set by launchd:
```typescript
const PLIST_PATH = `${process.env.HOME}/Library/LaunchAgents/${SERVICE_NAME}.plist`;
```

## For Future Users

Just run:
```bash
zsh ~/git/mlx-pi-local/setup-mlx-pi.sh
```

**No manual path editing needed!** The script handles everything automatically.

## Files Modified

| File | Change |
|------|--------|
| `setup-mlx-pi.sh` | Added placeholder replacement and dynamic plist generation |
| `pi/models.json` | Replaced `/Users/sbramel` with `{{HOME}}` |
| `pi/extensions/model-router.ts` | Replaced `/Users/sbramel` with `{{HOME}}` and simplified PLIST_PATH |
| `launchd/local.mlx.server.plist` | ⚠️ No longer used (generated dynamically) |

