// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.Environment;
import android.os.ParcelFileDescriptor;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;

/**
 * Reads, writes and deletes one pack destination for Thor Assistant. It holds the right to
 * enter other apps' directories so that the assistant, which has a WebView and the
 * network, does not. Bytes travel through a pipe the caller provides.
 */
public final class PackWriterProvider extends ContentProvider {

    private static final String PERMISSION = "com.astraloid.permission.PACK_WRITE";
    private static final String CALLER = "com.thor.assistant";
    private static final int MAX_BYTES = 4 * 1024 * 1024;

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public Bundle call(String method, String app, Bundle extras) {
        // call() is not covered by android:permission: check here.
        getContext().enforceCallingPermission(PERMISSION, "pack writer");
        if (!CALLER.equals(getCallingPackage())) {
            throw new SecurityException("pack writer: unexpected caller " + getCallingPackage());
        }
        ParcelFileDescriptor pipe = extras == null ? null
            : extras.getParcelable("pipe", ParcelFileDescriptor.class);
        String dest = extras == null ? null : extras.getString("dest");
        Bundle out = new Bundle();
        try (ParcelFileDescriptor fd = pipe) {
            PackPolicy.check(app, dest);
            // Resolved per call: before the first unlock there is no shared storage.
            PackStore store = new PackStore(Environment.getExternalStorageDirectory(),
                getContext().getFilesDir());
            File target = store.resolve(dest);
            if ("read".equals(method)) {
                byte[] data = store.read(target);
                out.putBoolean("exists", data != null);
                if (data != null) {
                    try (OutputStream stream = new ParcelFileDescriptor.AutoCloseOutputStream(fd.dup())) {
                        stream.write(data);
                    }
                }
            } else if ("delete".equals(method)) {
                Files.deleteIfExists(target.toPath());
            } else if ("write".equals(method)) {
                try (InputStream stream = new ParcelFileDescriptor.AutoCloseInputStream(fd.dup())) {
                    byte[] data = stream.readNBytes(MAX_BYTES + 1);
                    if (data.length > MAX_BYTES) throw new IOException("file too large: " + dest);
                    if (data.length != extras.getInt("length", -1)) {
                        throw new IOException("truncated transfer: " + dest);
                    }
                    store.write(target, data);
                }
            } else {
                throw new IllegalArgumentException("unknown method " + method);
            }
        } catch (IOException | PackStore.Invalid | PackManifest.Invalid e) {
            out.putString("error", e.getMessage());
        }
        return out;
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        throw new UnsupportedOperationException();
    }

    @Override
    public String getType(Uri uri) {
        return null;
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int delete(Uri uri, String selection, String[] args) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] args) {
        throw new UnsupportedOperationException();
    }
}
