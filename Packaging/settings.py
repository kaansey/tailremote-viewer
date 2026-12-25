# SPDX-License-Identifier: AGPL-3.0
# dmgbuild Finder layout; no Finder automation or installer executables.
import os

app = defines["app"]
files = [app, defines["instructions"]]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
filesystem = "HFS+"
icon = os.path.join(app, "Contents", "Resources", "Relay.icns")
background = defines["background"]
icon_locations = {"TailRemote Viewer.app": (165, 165), "Applications": (455, 165),
                  "START HERE.txt": (510, 325)}
window_rect = ((180, 160), (620, 410))
icon_size = 92
text_size = 13
default_view = "icon-view"
arrange_by = None
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
