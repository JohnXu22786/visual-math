package dev.visualmath.visual_math;

/** Restricts WebView loads to a single relative Flutter asset bundle path. */
final class MathEditorAssetPath {
    private MathEditorAssetPath() {}

    static boolean isSafe(String path) {
        if (path == null || path.isEmpty() || path.startsWith("/") ||
                path.indexOf('\\') >= 0 || path.indexOf('?') >= 0 ||
                path.indexOf('#') >= 0 || path.indexOf('%') >= 0 ||
                path.matches("^[A-Za-z][A-Za-z0-9+.-]*:.*")) {
            return false;
        }
        String[] segments = path.split("/", -1);
        for (String segment : segments) {
            if (segment.isEmpty() || ".".equals(segment) || "..".equals(segment)) {
                return false;
            }
        }
        return true;
    }
}
