package dev.visualmath.visual_math;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;

import androidx.annotation.NonNull;
import androidx.core.content.ContextCompat;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

public final class VisualMathPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private MethodChannel channel;
    private Context context;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "visual_math/android");
        channel.setMethodCallHandler(this);
        binding.getPlatformViewRegistry().registerViewFactory(
            "visual_math/editor",
            new PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                @Override
                public PlatformView create(Context context, int viewId, Object args) {
                    try {
                        return new MathEditorPlatformView(
                            context, binding.getBinaryMessenger(), viewId, args);
                    } catch (RuntimeException creationFailure) {
                        return new MathEditorCreationFailedView(
                            context, binding.getBinaryMessenger(), viewId);
                    }
                }
            });
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if ("hasInternetPermission".equals(call.method)) {
            boolean declared;
            try {
                String[] permissions = context.getPackageManager()
                    .getPackageInfo(context.getPackageName(), PackageManager.GET_PERMISSIONS)
                    .requestedPermissions;
                declared = false;
                if (permissions != null) {
                    for (String permission : permissions) {
                        if (Manifest.permission.INTERNET.equals(permission)) {
                            declared = true;
                            break;
                        }
                    }
                }
            } catch (PackageManager.NameNotFoundException exception) {
                result.error("permission_lookup_failed", exception.getMessage(), null);
                return;
            }
            result.success(declared && ContextCompat.checkSelfPermission(context, Manifest.permission.INTERNET)
                == PackageManager.PERMISSION_GRANTED);
        } else {
            result.notImplemented();
        }
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        if (channel != null) channel.setMethodCallHandler(null);
        channel = null;
        context = null;
    }
}
