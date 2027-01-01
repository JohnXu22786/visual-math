package dev.visualmath.visual_math;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public final class MathEditorLifecycleTest {
    @Test
    public void hostPackagedAssetsAreAllowedWhileTraversalAndUrlsAreRejected() {
        assertTrue(MathEditorAssetPath.isSafe("assets/editor/editor.html"));
        assertTrue(MathEditorAssetPath.isSafe(
                "packages/visual_math/assets/vendor/mathlive/editor.html"));
        assertFalse(MathEditorAssetPath.isSafe("../editor.html"));
        assertFalse(MathEditorAssetPath.isSafe("assets/%2e%2e/editor.html"));
        assertFalse(MathEditorAssetPath.isSafe("https://example.test/editor.html"));
    }

    @Test
    public void activeRendererLossIsHandledAndReportedOnce() {
        MathEditorLifecycle lifecycle = new MathEditorLifecycle();
        assertTrue(lifecycle.attach());
        assertTrue(lifecycle.canDeliverToDart());
        assertTrue(lifecycle.markRendererGone());
        assertFalse(lifecycle.canDeliverToDart());
        assertFalse(lifecycle.markRendererGone());
    }

    @Test
    public void rendererLossAfterDartRetiresViewIsHandledWithoutCallback() {
        MathEditorLifecycle lifecycle = new MathEditorLifecycle();
        assertTrue(lifecycle.attach());
        assertTrue(lifecycle.beginDispose());
        assertFalse(lifecycle.canDeliverToDart());
        assertTrue(lifecycle.markRendererGone());
        assertFalse(lifecycle.canDeliverToDart());
        assertFalse(lifecycle.beginDispose());
    }

    @Test
    public void staleAttachCannotStartLoadAfterRetirement() {
        MathEditorLifecycle lifecycle = new MathEditorLifecycle();
        assertTrue(lifecycle.beginDispose());
        assertFalse(lifecycle.attach());
        assertFalse(lifecycle.canDeliverToDart());
    }
}
