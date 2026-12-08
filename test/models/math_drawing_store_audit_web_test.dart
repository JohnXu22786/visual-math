import '../support/drawing_store_audit_web_stub.dart'
    if (dart.library.js_interop) '../support/drawing_store_audit_web_browser.dart'
    as browser_test;

void main() => browser_test.register();
