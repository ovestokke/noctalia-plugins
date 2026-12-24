## Requirements

The Linux engine is included. No Rust installation, build or separate download is needed. `xdg-open` opens the attribution and terms links. The universal package uses `sh` and `uname` to select the x86_64 or ARM64 engine.

## Install

From an extracted package, run `./install.sh`. It checks the system, installs only the plugin directory and adds a dedicated local source. If a conflicting Pixel Weather source exists, it stops without changing it.

You can also add the package's extracted directory as a `path` source in **Settings → Plugins**, then enable **Pixel Weather**. Close any other source with the same ID first.

Open Pixel Weather from the bar dropdown or with the command below. Configure location and MET forecasts under **Settings → Plugins → Pixel Weather**. Until forecasts are enabled, the fjord follows local sunlight without contacting MET.

If you already use the old Pixel Weather prototype or source-only edition, disable it and resolve the duplicate source before enabling this edition. They have the same plugin ID.

## Update and uninstall

For a Git source, refresh the source in **Settings → Plugins**. The engine updates with the plugin. For a local path source, keep the extracted directory in place and replace it only after closing the panel and disabling the plugin.

To uninstall, remove the optional widget and disable Pixel Weather. Remove the dedicated source if no longer needed. No engine was installed on your system PATH. The local data and cache described below may remain.
