package dev.visualmath.visual_math;

import android.content.Context;
import android.graphics.Color;
import android.view.View;
import android.widget.FrameLayout;

import androidx.annotation.NonNull;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.platform.PlatformView;

/** Error surface used when Android cannot construct the native editor WebView. */
final class MathEditorCreationFailedView implements PlatformView, MethodChannel.MethodCallHandler {
    private final FrameLayout view;
    private final MethodChannel channel;
    private boolean disposed;

    MathEditorCreationFailedView(Context context, BinaryMessenger messenger, int id) {
        view = new FrameLayout(context);
        view.setBackgroundColor(Color.TRANSPARENT);
        channel = new MethodChannel(messenger, "visual_math/editor/" + id);
        channel.setMethodCallHandler(this);
    }

    @Override public View getView() { return view; }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if ("attach".equals(call.method)) {
            result.error("editor_creation_failed", "The native editor could not be created", null);
        } else {
            result.notImplemented();
        }
    }

    @Override
    public void dispose() {
        if (disposed) return;
        disposed = true;
        channel.setMethodCallHandler(null);
    }
}
