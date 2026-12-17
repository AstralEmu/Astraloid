// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.Context;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.util.Log;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;

/** The assistant's side of the pack writer. */
final class PackFiles {

    private static final Uri WRITER = Uri.parse("content://com.astraloid.packwriter");

    private final Context context;

    PackFiles(Context context) {
        this.context = context;
    }

    /** The current bytes of a destination, or null when the file does not exist. */
    byte[] read(String app, String dest) throws IOException {
        ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
        FutureTask<byte[]> reader = new FutureTask<>(() -> {
            try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0])) {
                return in.readAllBytes();
            }
        });
        new Thread(reader, "pack-read").start();
        Bundle reply = call("read", app, dest, new Bundle(), pipe[1]);
        try {
            byte[] data = reader.get();
            return reply.getBoolean("exists") ? data : null;
        } catch (InterruptedException | ExecutionException e) {
            throw new IOException("cannot read " + dest, e);
        }
    }

    void write(String app, String dest, byte[] data) throws IOException {
        ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
        new Thread(() -> {
            try (OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
                out.write(data);
            } catch (IOException e) {
                // The writer compares the length and reports the short transfer.
                Log.w("ThorConfigPacks", dest + ": " + e.getMessage());
            }
        }, "pack-write").start();
        Bundle extras = new Bundle();
        extras.putInt("length", data.length);
        call("write", app, dest, extras, pipe[0]);
    }

    void delete(String app, String dest) throws IOException {
        call("delete", app, dest, new Bundle(), null);
    }

    private Bundle call(String method, String app, String dest, Bundle extras,
            ParcelFileDescriptor end) throws IOException {
        // Closing our copy of the writer's end lets the other side see the end of the stream.
        try (ParcelFileDescriptor fd = end) {
            extras.putString("dest", dest);
            extras.putParcelable("pipe", fd);
            Bundle reply = context.getContentResolver().call(WRITER, method, app, extras);
            if (reply == null) throw new IOException("the pack writer is not installed");
            String error = reply.getString("error");
            if (error != null) throw new IOException(error);
            return reply;
        }
    }
}
