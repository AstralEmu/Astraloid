// SPDX-License-Identifier: MPL-2.0
package android.graphics;

public class Bitmap {
    public enum Config { ARGB_8888 }
    public enum CompressFormat { PNG }
    public static Bitmap createBitmap(int width, int height, Config config) { return new Bitmap(); }
    public boolean compress(CompressFormat format, int quality, java.io.OutputStream out) { return true; }
    public void recycle() { }
}
