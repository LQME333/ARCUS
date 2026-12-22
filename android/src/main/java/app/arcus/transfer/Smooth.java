package app.arcus.transfer;

import android.app.Activity;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.Display;
import android.view.Window;
import android.view.WindowManager;

/**
 * 120 Hz while the user touches, scrolls or something animates; the system's own rate the rest of the time.
 * On LTPO screens the system lowers the rate again by itself once Arcus stops asking; on other screens the
 * display goes back to its usual mode, so a still screen does not cost extra battery.
 */
final class Smooth {
    private static final float TARGET = 120f;
    private static final long HOLD = 1500;
    private final Activity activity;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable relax = () -> apply(false);
    private boolean high;
    private int mode = -1;

    Smooth(Activity activity) { this.activity = activity; }

    /** Something moves now: raise the rate (once) and keep it until nothing has moved for a moment. */
    void poke() {
        if (!high) apply(true);
        main.removeCallbacks(relax);
        main.postDelayed(relax, HOLD);
    }

    /** The screen changed (a foldable opened or closed): its fast mode is looked up again. */
    void reset() { mode = -1; }

    private void apply(boolean on) {
        high = on;
        Window window = activity.getWindow();
        if (window == null) return;
        int id = on ? highMode() : 0;
        WindowManager.LayoutParams lp = window.getAttributes();
        if (lp.preferredDisplayModeId == id) return;
        lp.preferredDisplayModeId = id;
        window.setAttributes(lp);
    }

    /** The display mode closest to 120 Hz at the current resolution (0 when the screen has no fast mode). */
    private int highMode() {
        if (mode >= 0) return mode;
        mode = 0;
        try {
            Display display = Build.VERSION.SDK_INT >= 30 ? activity.getDisplay() : activity.getWindowManager().getDefaultDisplay();
            if (display == null) return mode;
            Display.Mode current = display.getMode();
            float best = Float.MAX_VALUE;
            for (Display.Mode m : display.getSupportedModes()) {
                if (m.getPhysicalWidth() != current.getPhysicalWidth() || m.getPhysicalHeight() != current.getPhysicalHeight()) continue;
                float rate = m.getRefreshRate(), distance = Math.abs(rate - TARGET);
                if (rate >= 90 && distance < best) { best = distance; mode = m.getModeId(); }
            }
        } catch (RuntimeException ignored) { mode = 0; }
        return mode;
    }
}
