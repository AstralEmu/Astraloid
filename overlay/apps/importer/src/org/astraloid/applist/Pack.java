// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** The current pack and what was already handed to Obtainium. */
final class Pack {
    private static final String OFFERED = "offered";
    static final String TAG_KEY = "tag";
    private static final String BASE_KEY = "base";

    private final Context context;

    Pack(Context context) {
        this.context = context;
    }

    SharedPreferences state() {
        return context.getSharedPreferences("state", Context.MODE_PRIVATE);
    }

    Map<String, String> pin() throws IOException {
        return Plan.parsePin(read(new File(context.getString(R.string.pin_path))));
    }

    File downloaded() {
        return new File(context.getFilesDir(), "pack.json");
    }

    /** Records a verified download made on top of the ROM pack version `base`. */
    void downloadedFrom(String tag, String base) {
        state().edit().putString(TAG_KEY, tag).putString(BASE_KEY, base).apply();
    }

    /** True when the downloaded pack is newer than the one of this ROM. */
    boolean usesDownload(String base) {
        return downloaded().isFile() && base.equals(state().getString(BASE_KEY, null));
    }

    /** Entries of the pack. Its "settings" block is never forwarded to Obtainium. */
    List<JSONObject> apps() throws IOException, JSONException {
        File file = usesDownload(pin().get("PACK_VERSION"))
                ? downloaded() : new File(context.getString(R.string.pack_path));
        return parse(read(file));
    }

    static List<JSONObject> parse(String json) throws JSONException {
        JSONArray array = new JSONObject(json).getJSONArray("apps");
        List<JSONObject> apps = new ArrayList<>();
        for (int i = 0; i < array.length(); i++) {
            JSONObject app = array.getJSONObject(i);
            app.getString("id");
            app.getString("url");
            apps.add(app);
        }
        return apps;
    }

    private Set<String> offered() {
        return new HashSet<>(state().getStringSet(OFFERED, new HashSet<>()));
    }

    List<String> pending() throws IOException, JSONException {
        List<String> ids = new ArrayList<>();
        for (JSONObject app : apps()) {
            ids.add(app.getString("id"));
        }
        return Plan.pending(ids, offered());
    }

    void forgetOffered() {
        state().edit().remove(OFFERED).apply();
    }

    /**
     * Opens Obtainium's import confirmation with the next pending entries.
     * Obtainium writes its own list, and only after the user confirms.
     */
    void sendPending() throws IOException, JSONException {
        List<String> pending = pending();
        List<JSONObject> entries = new ArrayList<>();
        List<Integer> lengths = new ArrayList<>();
        for (JSONObject app : apps()) {
            if (pending.contains(app.getString("id"))) {
                entries.add(app);
                lengths.add(Uri.encode(app.toString()).length());
            }
        }
        JSONArray batch = new JSONArray();
        Set<String> offered = offered();
        int count = Plan.batchSize(lengths, Plan.MAX_LINK_CHARS);
        for (JSONObject app : entries.subList(0, count)) {
            batch.put(app);
            offered.add(app.getString("id"));
        }
        context.startActivity(new Intent(Intent.ACTION_VIEW,
                Uri.parse("obtainium://apps/" + Uri.encode(batch.toString())))
                .setPackage(context.getString(R.string.obtainium_package))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        state().edit().putStringSet(OFFERED, offered).apply();
    }

    private static String read(File file) throws IOException {
        return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
    }
}
