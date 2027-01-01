package android.widget;
import android.content.Context;
import android.content.res.Resources;
import android.view.MotionEvent;
import java.util.ArrayList;
import java.util.List;
/** A view stand-in with the post and remove callbacks of a handler on a virtual clock. */
public class TextView {
    private final Resources mResources = new Resources();
    private final List<Object[]> mQueue = new ArrayList<>();
    private long mNow;
    private int mWidth;
    private int mHeight;
    public TextView(final Context context) {}
    public Resources getResources() { return mResources; }
    public void setMaxLines(final int n) {}
    public void setGravity(final int g) {}
    public void setClickable(final boolean c) {}
    public void setTextSize(final int unit, final float size) {}
    public void setMinimumWidth(final int w) {}
    public void setPadding(final int l, final int t, final int r, final int b) {}
    public void setText(final int id) {}
    public void setContentDescription(final CharSequence d) {}
    public void setPressed(final boolean p) {}
    public void setActivated(final boolean a) {}
    public void setSelected(final boolean s) {}
    public int getWidth() { return mWidth; }
    public int getHeight() { return mHeight; }
    public boolean onTouchEvent(final MotionEvent event) { return false; }
    public boolean performClick() { return false; }
    protected void onDetachedFromWindow() {}
    public void layout(final int w, final int h) { mWidth = w; mHeight = h; }
    public boolean postDelayed(final Runnable r, final long delay) {
        mQueue.add(new Object[] {mNow + delay, r});
        return true;
    }
    public boolean removeCallbacks(final Runnable r) {
        return mQueue.removeIf(e -> e[1] == r);
    }
    public int pending() { return mQueue.size(); }
    /** Runs every callback due within the next ms, in time order, as the looper would. */
    public void advance(final long ms) {
        final long end = mNow + ms;
        while (true) {
            Object[] next = null;
            for (final Object[] e : mQueue) {
                if ((Long) e[0] <= end && (next == null || (Long) e[0] < (Long) next[0])) {
                    next = e;
                }
            }
            if (next == null) {
                break;
            }
            mQueue.remove(next);
            mNow = (Long) next[0];
            ((Runnable) next[1]).run();
        }
        mNow = end;
    }
}
