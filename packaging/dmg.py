# The window of the disk image, for dmgbuild (called by package.sh).
app = defines["app"]  # noqa: F821, dmgbuild provides it

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
# Not hide_extensions: that marks the app itself and breaks its signature.
badge_icon = None

background = "packaging/background.png"  # and its @2x twin
window_rect = ((240, 180), (660, 468))
default_view = "icon-view"
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
arrange_by = None
icon_size = 112
text_size = 13
icon_locations = {"OpenWhisper.app": (170, 178), "Applications": (490, 178)}
