package com.thor.assistant;

import android.app.ActivityTaskManager;
import android.content.Context;
import android.media.AudioManager;
import android.media.AudioPlaybackConfiguration;
import android.os.Handler;
import android.os.Looper;
import android.os.RemoteException;
import android.util.Log;
import android.view.Display;

import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Volume of the bottom panel: LineageOS has no per-display volume, so the gain
 * is applied to the players of the applications visible on that panel, on top
 * of the media volume.
 */
final class ThorBottomVolume extends AudioManager.AudioPlaybackCallback {

    private static final String TAG = "ThorBottomVolume";
    private static final String KEY = "bottom_volume";

    private final Context context;
    private final AudioManager audio;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Set<Integer> attenuated = new HashSet<>();

    ThorBottomVolume(Context context) {
        this.context = context;
        this.audio = context.getSystemService(AudioManager.class);
    }

    void start() {
        audio.registerAudioPlaybackCallback(this, handler);
        refresh();
    }

    int level() {
        return context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .getInt(KEY, ControlValues.VOLUME_STEPS);
    }

    void setLevel(int level) {
        context.getSharedPreferences("thor", Context.MODE_PRIVATE)
            .edit().putInt(KEY, ControlValues.clampVolume(level)).apply();
        refresh();
    }

    /** Called when a task may have changed panel. */
    void refresh() {
        handler.post(() -> apply(audio.getActivePlaybackConfigurations()));
    }

    @Override
    public void onPlaybackConfigChanged(List<AudioPlaybackConfiguration> configs) {
        apply(configs);
    }

    private void apply(List<AudioPlaybackConfiguration> configs) {
        Set<Integer> bottom = bottomUids();
        float gain = ControlValues.volumeGain(level());
        for (AudioPlaybackConfiguration config : configs) {
            if (!config.isActive()) continue;
            int player = config.getPlayerInterfaceId();
            boolean onBottom = bottom.contains(config.getClientUid());
            // Players never attenuated are left alone.
            if (!onBottom && !attenuated.contains(player)) continue;
            try {
                config.getPlayerProxy().setVolume(onBottom ? gain : 1.0f);
                if (onBottom) attenuated.add(player);
                else attenuated.remove(player);
            } catch (IllegalStateException e) {
                Log.w(TAG, "player released", e);
            }
        }
    }

    private Set<Integer> bottomUids() {
        Set<Integer> uids = new HashSet<>();
        Display bottom = ThorDisplays.secondary(context);
        if (bottom == null) return uids;
        try {
            for (ActivityTaskManager.RootTaskInfo task : ActivityTaskManager.getService()
                    .getAllRootTaskInfosOnDisplay(bottom.getDisplayId())) {
                if (task.visible && task.topActivityInfo != null) {
                    uids.add(task.topActivityInfo.applicationInfo.uid);
                }
            }
        } catch (RemoteException e) {
            Log.w(TAG, "cannot list the bottom panel tasks", e);
        }
        return uids;
    }
}
