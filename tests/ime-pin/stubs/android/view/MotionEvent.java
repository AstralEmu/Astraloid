package android.view;
public class MotionEvent {
    public static final int ACTION_DOWN = 0;
    public static final int ACTION_UP = 1;
    public static final int ACTION_MOVE = 2;
    public static final int ACTION_CANCEL = 3;
    private final int mAction;
    private final float mX;
    private final float mY;
    public MotionEvent(final int action, final float x, final float y) { mAction = action; mX = x; mY = y; }
    public int getActionMasked() { return mAction; }
    public float getX() { return mX; }
    public float getY() { return mY; }
}
