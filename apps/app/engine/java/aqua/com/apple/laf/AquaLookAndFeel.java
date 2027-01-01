package com.apple.laf;

import javax.swing.plaf.basic.BasicLookAndFeel;

/**
 * Stand-in for Java 8's macOS look and feel, prepended to the boot classpath.
 * The real one loads the native library "osxui", which does not exist on iOS,
 * so anything that touches it (FlatLaf, used by FDPClient) crashes.
 */
public class AquaLookAndFeel extends BasicLookAndFeel {
    @Override public String getName() { return "Mac OS X"; }
    @Override public String getID() { return "Aqua"; }
    @Override public String getDescription() { return "Stand-in Aqua look and feel"; }
    @Override public boolean isNativeLookAndFeel() { return true; }
    @Override public boolean isSupportedLookAndFeel() { return true; }
}
