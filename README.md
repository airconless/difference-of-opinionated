# Difference of Opinionated

> *it's not wrong, it's just a **Difference of Opinionated***

![Difference of Opinionated](https://pbs.twimg.com/media/BoXUpyeCQAA2WhY?format=webp&name=large)

Omarchy setup CLI to debloat and opinionate it to your own. 

## Preview

![Main menu](assets/01-menu.png)

## Quick start

```bash
curl -fsSL https://raw.githubusercontent.com/airconless/difference-of-opinionated/main/install.sh | bash
```

Then run it anytime with:

```bash
opinionate
```

Or if you already cloned the repo:

```bash
# Interactive wizard (Guided setup / YOLO mode / Dry run)
./setup.sh
```

## How it works

### 1. Clean
Pick preinstalled packages, web apps, TUIs, and launchers to remove.

![Clean preinstalls](assets/02-clean.png)

### 2. Apps
Install curated Arch, AUR, Omarchy, and plugin picks.

![Install apps](assets/03-apps.png)

### 3. Defaults & Keybindings
Set your default terminal, browser, editor, file manager, dock visibility, and keybinding presets.

![Defaults & Keybindings](assets/04-defaults.png)

### 4. Dotfiles & Hyprland
Live-preview window/input tweaks, symlink `~/.config/hypr/`, and validate with `hyprctl`.

![Dotfiles & Hyprland](assets/05-dotfiles.png)

### 5. Branding
Customize your ASCII wordmark, colors, and apply to screensaver, About, Limine, Plymouth, and greetd.

![Branding studio](assets/06-branding.png)

All your choices are saved in `rice.toml` for future YOLO runs.
