package dev.visualmath.visual_math;

/** Synchronized lifecycle gate shared by platform-view callbacks and teardown. */
final class MathEditorLifecycle {
    private boolean dartAttached;
    private boolean disposed;
    private boolean rendererGone;

    synchronized boolean attach() {
        if (disposed || rendererGone) return false;
        dartAttached = true;
        return true;
    }

    synchronized boolean beginDispose() {
        if (disposed) return false;
        disposed = true;
        return true;
    }

    /** Returns true only for the first renderer callback, even after disposal. */
    synchronized boolean markRendererGone() {
        if (rendererGone) return false;
        rendererGone = true;
        return true;
    }

    synchronized boolean canDeliverToDart() {
        return dartAttached && !disposed && !rendererGone;
    }

    synchronized boolean isDisposed() { return disposed; }
    synchronized boolean isRendererGone() { return rendererGone; }
}
