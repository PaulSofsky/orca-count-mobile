package com.orcainventory.count;

import android.Manifest;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.util.Base64;
import com.getcapacitor.JSObject;
import com.getcapacitor.PermissionState;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import com.getcapacitor.annotation.Permission;
import com.getcapacitor.annotation.PermissionCallback;

/**
 * The microphone, given straight to the voice listener in the page as one steady stream of sound:
 * 16,000 samples a second, one channel, sent ten times a second. No recording and no stitching.
 */
@CapacitorPlugin(
    name = "MicStream",
    permissions = { @Permission(strings = { Manifest.permission.RECORD_AUDIO }, alias = "microphone") }
)
public class MicStreamPlugin extends Plugin {

    private static final int RATE = 16000;
    private AudioRecord recorder;
    private Thread reader;
    private volatile boolean running = false;

    @PluginMethod
    public void start(PluginCall call) {
        if (getPermissionState("microphone") != PermissionState.GRANTED) {
            requestPermissionForAlias("microphone", call, "afterPermission");
            return;
        }
        begin(call);
    }

    @PermissionCallback
    private void afterPermission(PluginCall call) {
        if (getPermissionState("microphone") == PermissionState.GRANTED) {
            begin(call);
        } else {
            call.reject("denied");
        }
    }

    private synchronized void begin(PluginCall call) {
        if (!running) {
            int min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
            try {
                recorder = new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, Math.max(min, RATE));
            } catch (SecurityException error) {
                call.reject("denied");
                return;
            }
            if (recorder.getState() != AudioRecord.STATE_INITIALIZED) {
                recorder.release();
                recorder = null;
                call.reject("failed");
                return;
            }
            recorder.startRecording();
            running = true;
            final AudioRecord source = recorder;
            reader = new Thread(() -> {
                short[] buffer = new short[RATE / 10];
                while (running) {
                    int count = source.read(buffer, 0, buffer.length);
                    if (count <= 0) continue;
                    byte[] bytes = new byte[count * 2];
                    for (int index = 0; index < count; index++) {
                        bytes[index * 2] = (byte) (buffer[index] & 0xff);
                        bytes[index * 2 + 1] = (byte) ((buffer[index] >> 8) & 0xff);
                    }
                    JSObject data = new JSObject();
                    data.put("pcm", Base64.encodeToString(bytes, Base64.NO_WRAP));
                    notifyListeners("audio", data);
                }
            });
            reader.start();
        }
        JSObject result = new JSObject();
        result.put("rate", RATE);
        call.resolve(result);
    }

    @PluginMethod
    public void stop(PluginCall call) {
        end();
        call.resolve();
    }

    @Override
    protected void handleOnDestroy() {
        end();
    }

    private synchronized void end() {
        running = false;
        if (reader != null) {
            try {
                reader.join(500);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
            reader = null;
        }
        if (recorder != null) {
            try {
                recorder.stop();
            } catch (IllegalStateException ignored) {
                // already stopped
            }
            recorder.release();
            recorder = null;
        }
    }
}
