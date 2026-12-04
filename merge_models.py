#!/usr/bin/env python3
"""
Merge new models into existing pi models.json without overwriting existing ones.
Preserves user-configured providers and models, adds only missing ones.
"""
import json
import sys
from pathlib import Path

def load_json(path: Path):
    if path.exists():
        return json.loads(path.read_text())
    return {}

def save_json(path: Path, data):
    path.write_text(json.dumps(data, indent=2))

def merge_models(existing_path: Path, new_path: Path, home_dir: str = None):
    existing = load_json(existing_path)
    # Substitute __HOME__ in new template
    new_text = new_path.read_text()
    if home_dir:
        new_text = new_text.replace('__HOME__', home_dir)
    new = json.loads(new_text)
    
    # Ensure providers dict exists
    if "providers" not in existing:
        existing["providers"] = {}
    if "providers" not in new:
        return existing
    
    for provider_name, new_provider in new["providers"].items():
        if provider_name not in existing["providers"]:
            # New provider - add it entirely
            existing["providers"][provider_name] = new_provider
            print(f"  Added new provider: {provider_name}")
        else:
            # Provider exists - merge models
            existing_provider = existing["providers"][provider_name]
            if "models" not in existing_provider:
                existing_provider["models"] = []
            if "models" not in new_provider:
                continue
            
            # Create lookup of existing model IDs
            existing_ids = {m.get("id") for m in existing_provider["models"]}
            
            for model in new_provider["models"]:
                model_id = model.get("id")
                if model_id and model_id not in existing_ids:
                    existing_provider["models"].append(model)
                    print(f"  Added model to {provider_name}: {model.get('name', model_id)}")
                elif model_id:
                    print(f"  Skipped existing model in {provider_name}: {model.get('name', model_id)}")
    
    return existing

def main():
    if len(sys.argv) < 3 or len(sys.argv) > 4:
        print("Usage: merge_models.py <existing_models.json> <new_models.json> [home_dir]")
        sys.exit(1)
    
    existing_path = Path(sys.argv[1])
    new_path = Path(sys.argv[2])
    home_dir = sys.argv[3] if len(sys.argv) == 4 else None
    
    merged = merge_models(existing_path, new_path, home_dir)
    save_json(existing_path, merged)
    print(f"Merged models saved to {existing_path}")

if __name__ == "__main__":
    main()