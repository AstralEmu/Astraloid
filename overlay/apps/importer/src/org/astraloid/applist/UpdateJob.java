// SPDX-License-Identifier: MPL-2.0

package org.astraloid.applist;

import android.app.job.JobParameters;
import android.app.job.JobService;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Map;

/** Daily: fetches a newer release of the pack, then offers its new entries. */
public final class UpdateJob extends JobService {
    private static final int MAX_BYTES = 4 * 1024 * 1024;
    private static final int TIMEOUT_MS = 30_000;

    @Override
    public boolean onStartJob(JobParameters params) {
        new Thread(() -> {
            boolean retry = false;
            try {
                update();
                Offer.notifyIfPending(this);
            } catch (IOException e) {
                Log.w(Offer.TAG, "pack update failed, will retry", e);
                retry = true;
            } catch (JSONException | NoSuchAlgorithmException | IllegalArgumentException e) {
                Log.e(Offer.TAG, "pack update refused", e);
            }
            jobFinished(params, retry);
        }).start();
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters params) {
        return true;
    }

    private void update() throws IOException, JSONException, NoSuchAlgorithmException {
        Pack pack = new Pack(this);
        Map<String, String> pin = pack.pin();
        String base = pin.get("PACK_VERSION");
        JSONObject release = new JSONObject(new String(
                get(Plan.latestReleaseApi(pin.get("PACK_URL"))), StandardCharsets.UTF_8));
        String tag = release.getString("tag_name");
        String current = pack.usesDownload(base)
                ? pack.state().getString(Pack.TAG_KEY, base) : base;
        if (tag.equals(current)) {
            return;
        }
        String wanted = Plan.assetName(pin.get("PACK_ASSET"), base, tag);
        JSONArray assets = release.getJSONArray("assets");
        for (int i = 0; i < assets.length(); i++) {
            JSONObject asset = assets.getJSONObject(i);
            if (!wanted.equals(asset.getString("name"))) {
                continue;
            }
            byte[] body = get(asset.getString("browser_download_url"));
            if (!("sha256:" + sha256(body)).equals(asset.getString("digest"))) {
                throw new IOException("digest mismatch for " + wanted);
            }
            Pack.parse(new String(body, StandardCharsets.UTF_8));
            File partial = new File(getFilesDir(), "pack.json.part");
            Files.write(partial.toPath(), body);
            Files.move(partial.toPath(), pack.downloaded().toPath(),
                    StandardCopyOption.ATOMIC_MOVE);
            pack.downloadedFrom(tag, base);
            return;
        }
        throw new IllegalArgumentException("release " + tag + " has no asset " + wanted);
    }

    private static byte[] get(String address) throws IOException {
        if (!address.startsWith("https://")) {
            throw new IllegalArgumentException("not HTTPS: " + address);
        }
        HttpURLConnection connection = (HttpURLConnection) new URL(address).openConnection();
        connection.setConnectTimeout(TIMEOUT_MS);
        connection.setReadTimeout(TIMEOUT_MS);
        try {
            if (connection.getResponseCode() != HttpURLConnection.HTTP_OK) {
                throw new IOException("HTTP " + connection.getResponseCode() + " " + address);
            }
            try (InputStream in = connection.getInputStream()) {
                ByteArrayOutputStream body = new ByteArrayOutputStream();
                byte[] buffer = new byte[16384];
                for (int n = in.read(buffer); n >= 0; n = in.read(buffer)) {
                    body.write(buffer, 0, n);
                    if (body.size() > MAX_BYTES) {
                        throw new IOException("response too large: " + address);
                    }
                }
                return body.toByteArray();
            }
        } finally {
            connection.disconnect();
        }
    }

    private static String sha256(byte[] body) throws NoSuchAlgorithmException {
        StringBuilder hex = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(body)) {
            hex.append(String.format("%02x", b & 0xff));
        }
        return hex.toString();
    }
}
