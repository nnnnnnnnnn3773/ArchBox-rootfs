# KWin patches (applied at image build time, see build_kwin_in_rootfs)

Copied from the DroidDeck project (tools/desktop-kde/patches/) under the
same licenses as KWin itself (GPL-2.0-or-later). They let the nested
Wayland backend respect an independent inner desktop scale, select an
explicitly chosen render node when host dmabuf feedback cannot name a
DRM device, and forward host scroll-source events to apps. All three are
gated on the DROIDDECK_NESTED_SCALE environment variable at runtime,
which archbox-desktop does not need to set for the first two to apply
only their input/scale refinements where upstream code paths allow.
