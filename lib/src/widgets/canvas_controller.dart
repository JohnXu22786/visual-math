abstract interface class CanvasController {
  Future<void> load(String html);
  Future<dynamic> evaluateJavascript({required String source});
}
