// Installed only in the temporary project used by macos_render.py.
// Metal needs a real surface. Deny activation after Cocoa creates the first
// window, before Godot orders it front, then keep it out of the window list.
#import <AppKit/AppKit.h>
#include <gdextension_interface.h>
#include <sys/resource.h>
#include <unistd.h>

static id moveCheck, focusCheck, orderCheck, visibleCheck;
static bool prepared;
static int activations, keys, exposures;

static void inspect(void) {
	bool front = [NSWorkspace sharedWorkspace].frontmostApplication.processIdentifier == [NSProcessInfo processInfo].processIdentifier;
	fprintf(stdout, "EW_CHECK current=%d active=%d activations=%d keys=%d exposures=%d\n", front, NSApp.active, activations, keys, exposures);
}

static void quiet(NSWindow *window) {
	if (!window) return;
	window.alphaValue = 0;
	window.hasShadow = NO;
	window.ignoresMouseEvents = YES;
	if (!prepared) {
		fprintf(stdout, "EW_TEST_WINDOW alpha=0 before_order=%d, initial_visible=%d\n", !window.visible, window.visible);
		prepared = true;
		// The Metal surface exists now, before Godot requests foreground activation.
		if (window.visible || ![NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited]) {
			fputs("Cannot keep the GPU check in the background.\n", stderr);
			_exit(51);
		}
		inspect();
	}
}

static void setup(void *ud, GDExtensionInitializationLevel phase) {
	if (phase == GDEXTENSION_INITIALIZATION_SERVERS && NSApp) {
		setpriority(PRIO_PROCESS, 0, 8);
		// The Launch Services client can time out without stopping its app.
		const char *limit = getenv("EW_TEST_TIMEOUT");
		if (limit && atoi(limit) > 0) alarm(atoi(limit));
		NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
		focusCheck = [center addObserverForName:NSApplicationDidBecomeActiveNotification object:NSApp queue:nil usingBlock:^(NSNotification *note) {
			++activations;
		}];
		orderCheck = [center addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
			++keys;
		}];
		visibleCheck = [center addObserverForName:NSWindowDidExposeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
			NSWindow *win = note.object;
			if (win.isVisible && win.alphaValue > 0.0) ++exposures;
		}];
		[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
		moveCheck = [center addObserverForName:NSWindowDidMoveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
			quiet(note.object);
		}];
	}
	if (phase == GDEXTENSION_INITIALIZATION_SCENE && NSApp) {
		for (NSWindow *wnd in NSApp.windows) {
			quiet(wnd);
			[wnd orderOut:nil];
			fprintf(stdout, "EW_HIDDEN visible=%d focus=%d alpha=%.1f\n", wnd.visible, wnd.keyWindow, (float)wnd.alphaValue);
		}
	}
}

static void teardown(void *ud, GDExtensionInitializationLevel phase) {
	if (phase == GDEXTENSION_INITIALIZATION_SCENE && NSApp) {
		for (NSWindow *wnd in NSApp.windows) {
			fprintf(stdout, "EW_DONE visible=%d focus=%d alpha=%.1f\n", wnd.visible, wnd.keyWindow, (float)wnd.alphaValue);
		}
	}
	if (phase == GDEXTENSION_INITIALIZATION_SERVERS && moveCheck) {
		inspect();
		[[NSNotificationCenter defaultCenter] removeObserver:focusCheck];
		[[NSNotificationCenter defaultCenter] removeObserver:orderCheck];
		[[NSNotificationCenter defaultCenter] removeObserver:visibleCheck];
		[[NSNotificationCenter defaultCenter] removeObserver:moveCheck];
		moveCheck = nil;
	}
}

GDExtensionBool ew_test_window(GDExtensionInterfaceGetProcAddress proc, GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
	init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SERVERS;
	init->userdata = NULL;
	init->initialize = setup;
	init->deinitialize = teardown;
	return 1;
}
