package dev.visualmath.visual_math;

import android.content.Context;
import android.graphics.Color;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import androidx.annotation.NonNull;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.platform.PlatformView;

/** Android editor host whose renderer callback remains owned after Dart teardown. */
final class MathEditorPlatformView implements PlatformView, MethodChannel.MethodCallHandler {
    private final FrameLayout root;
    private final SafeWebView webView;
    private final MethodChannel channel;
    private final String assetPath;
    private final MathEditorLifecycle lifecycle = new MathEditorLifecycle();
    private boolean loadStarted;
    private final java.util.Set<MethodChannel.Result> pendingEvaluations =
            new java.util.HashSet<>();

    MathEditorPlatformView(Context context, BinaryMessenger messenger, int id, Object arguments) {
        @SuppressWarnings("unchecked")
        java.util.Map<String, Object> params = (java.util.Map<String, Object>) arguments;
        assetPath = (String) params.get("assetPath");
        boolean blockNetworkLoads = Boolean.TRUE.equals(params.get("blockNetworkLoads"));
        channel = new MethodChannel(messenger, "visual_math/editor/" + id);
        channel.setMethodCallHandler(this);

        root = new FrameLayout(context);
        root.setBackgroundColor(Color.TRANSPARENT);
        webView = new SafeWebView(context);
        webView.setBackgroundColor(Color.TRANSPARENT);
        webView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        webView.getSettings().setJavaScriptEnabled(true);
        webView.getSettings().setSupportZoom(false);
        webView.getSettings().setBuiltInZoomControls(false);
        try {
            webView.getSettings().setBlockNetworkLoads(blockNetworkLoads);
        } catch (SecurityException missingInternetPermission) {
            webView.getSettings().setBlockNetworkLoads(true);
        }
        webView.getSettings().setAllowFileAccess(false);
        webView.getSettings().setAllowFileAccessFromFileURLs(false);
        webView.getSettings().setAllowUniversalAccessFromFileURLs(false);
        webView.getSettings().setJavaScriptCanOpenWindowsAutomatically(false);
        webView.getSettings().setSupportMultipleWindows(false);
        webView.addJavascriptInterface(new JsBridge(), "visualMath");
        webView.setWebViewClient(new EditorWebViewClient());
        root.addView(webView, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    }

    private void startLoad() {
        if (!lifecycle.canDeliverToDart() || loadStarted) return;
        loadStarted = true;
        try {
            if (!MathEditorAssetPath.isSafe(assetPath)) {
                channel.invokeMethod("loadError", "Editor asset path is not a safe relative Flutter asset");
                return;
            }
            webView.loadUrl(assetUrl());
        } catch (RuntimeException error) {
            channel.invokeMethod("loadError", error.toString());
        }
    }

    private String assetUrl() {
        return "file:///android_asset/flutter_assets/" + assetPath;
    }

    @Override public View getView() { return root; }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        if (lifecycle.isDisposed() || lifecycle.isRendererGone()) {
            result.error("editor_unavailable", "WebView renderer is no longer available", null);
            return;
        }
        if ("attach".equals(call.method)) {
            if (!lifecycle.attach()) {
                result.error("editor_unavailable", "WebView has already been retired", null);
                return;
            }
            startLoad();
            result.success(null);
        } else if ("evaluateJavascript".equals(call.method)) {
            String source = call.argument("source");
            if (source == null) {
                result.error("invalid_arguments", "source is required", null);
                return;
            }
            pendingEvaluations.add(result);
            try {
                webView.evaluateJavascript(source, value -> {
                    if (!pendingEvaluations.remove(result)) return;
                    if (lifecycle.isDisposed() || lifecycle.isRendererGone()) {
                        result.error("editor_unavailable", "WebView renderer is no longer available", null);
                    } else {
                        result.success(value);
                    }
                });
            } catch (RuntimeException failure) {
                pendingEvaluations.remove(result);
                result.error("javascript_failed", "Unable to evaluate editor command", null);
            }
        } else if ("setFocus".equals(call.method)) {
            Boolean focused = call.argument("focused");
            if (Boolean.TRUE.equals(focused)) webView.requestFocus(); else webView.clearFocus();
            result.success(null);
        } else {
            result.notImplemented();
        }
    }

    @Override
    public void dispose() {
        if (!lifecycle.beginDispose()) return;
        channel.setMethodCallHandler(null);
        for (MethodChannel.Result pending : new java.util.ArrayList<>(pendingEvaluations)) {
            pending.error("editor_disposed", "WebView was disposed", null);
        }
        pendingEvaluations.clear();
        channel.setMethodCallHandler(null);
        root.removeView(webView);
        webView.destroyOnce();
    }

    private final class JsBridge {
        @JavascriptInterface
        public void postMessage(String message) {
            webView.post(() -> {
                if (!lifecycle.canDeliverToDart()) return;
                channel.invokeMethod("message", message);
            });
        }

        @JavascriptInterface
        public void setFocus(boolean focused) {
            webView.post(() -> {
                if (!lifecycle.canDeliverToDart()) return;
                if (focused) webView.requestFocus(); else webView.clearFocus();
            });
        }
    }

    private final class EditorWebViewClient extends WebViewClient {
        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            return !request.isForMainFrame() || !assetUrl().equals(request.getUrl().toString());
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, String url) {
            return !assetUrl().equals(url);
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request,
                                   android.webkit.WebResourceError error) {
            if (lifecycle.canDeliverToDart() && request.isForMainFrame()) {
                channel.invokeMethod("loadError", error.getDescription().toString());
            }
        }

        @Override
        public void onReceivedError(WebView view, int errorCode, String description,
                                    String failingUrl) {
            if (lifecycle.canDeliverToDart() && assetUrl().equals(failingUrl)) {
                channel.invokeMethod("loadError", description);
            }
        }

        @Override
        public void onPageFinished(WebView view, String url) {
            if (!lifecycle.canDeliverToDart() || !assetUrl().equals(url)) return;
            view.evaluateJavascript("(()=>{window.stroomMath.connectWeb(m=>window.visualMath.postMessage(JSON.stringify(m)),active=>window.visualMath.setFocus(active));})()", null);
        }

        @Override
        public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            if (!lifecycle.markRendererGone()) return true;
            root.removeView(view);
            webView.destroyOnce();
            for (MethodChannel.Result pending : new java.util.ArrayList<>(pendingEvaluations)) {
                pending.error("renderer_gone", "WebView renderer exited", null);
            }
            pendingEvaluations.clear();
            if (!lifecycle.isDisposed()) channel.invokeMethod("rendererGone", null);
            return true;
        }
    }

    private static final class SafeWebView extends WebView {
        private boolean destroyed;
        SafeWebView(Context context) { super(context); }
        void destroyOnce() {
            if (destroyed) return;
            destroyed = true;
            super.destroy();
        }
    }
}
