import 'package:flutter/foundation.dart';

import 'math_drawing_document.dart';
import 'math_drawing_storage_native.dart'
    if (dart.library.js_interop) 'math_drawing_storage_web.dart'
    as backend;

enum DrawingAuditSeverity { warning, blocking }

class DrawingAuditFinding {
  const DrawingAuditFinding(this.code, this.message, this.severity);

  final String code;
  final String message;
  final DrawingAuditSeverity severity;
}

class DrawingDocumentAudit {
  const DrawingDocumentAudit({
    required this.name,
    required this.isValid,
    this.finding,
  });

  final String name;
  final bool isValid;
  final DrawingAuditFinding? finding;
}

class MathDrawingStoreAudit {
  const MathDrawingStoreAudit({
    required this.documents,
    required this.findings,
  });

  final List<DrawingDocumentAudit> documents;
  final List<DrawingAuditFinding> findings;

  bool get canContinue => !findings.any(
    (finding) => finding.severity == DrawingAuditSeverity.blocking,
  );
}

/// Reads and validates the existing app-owned drawing store without creating,
/// migrating, repairing, or otherwise changing it.
class MathDrawingStoreAuditor {
  const MathDrawingStoreAuditor();

  Future<MathDrawingStoreAudit> audit() async {
    try {
      final records = [...await backend.readAuditDocuments()];
      records.sort(
        (a, b) =>
            (a['name'] as String? ?? '').compareTo(b['name'] as String? ?? ''),
      );
      final documents = <DrawingDocumentAudit>[];
      for (final record in records) {
        final name = record['name'] as String?;
        final source = record['source'];
        if (name == null || source is! String) {
          documents.add(
            DrawingDocumentAudit(
              name: name ?? 'Unknown drawing',
              isValid: false,
              finding: const DrawingAuditFinding(
                'unreadable_document',
                'This drawing could not be read.',
                DrawingAuditSeverity.warning,
              ),
            ),
          );
          continue;
        }
        if (record['unsafeMetadata'] == true) {
          documents.add(
            DrawingDocumentAudit(
              name: name,
              isValid: false,
              finding: const DrawingAuditFinding(
                'unsafe_document_metadata',
                'This drawing has unsafe storage metadata and needs attention.',
                DrawingAuditSeverity.warning,
              ),
            ),
          );
          continue;
        }
        final result = await compute(_validateDocument, [name, source]);
        documents.add(
          DrawingDocumentAudit(
            name: name,
            isValid: result == null,
            finding: result == null
                ? null
                : DrawingAuditFinding(
                    'invalid_document',
                    result,
                    DrawingAuditSeverity.warning,
                  ),
          ),
        );
      }
      return MathDrawingStoreAudit(
        documents: List.unmodifiable(documents),
        findings: const [],
      );
    } on Object {
      return const MathDrawingStoreAudit(
        documents: [],
        findings: [
          DrawingAuditFinding(
            'store_unavailable',
            'Drawing storage could not be safely checked.',
            DrawingAuditSeverity.blocking,
          ),
        ],
      );
    }
  }
}

String? _validateDocument(List<String> arguments) {
  try {
    final document = MathDrawingDocument.decode(arguments[1]);
    if (document.name != arguments[0])
      return 'The drawing name does not match its stored name.';
    document.validate();
    return null;
  } on Object {
    return 'This drawing is malformed or uses an unsupported format.';
  }
}
