import 'dart:typed_data';

/// Buiten de browser is er geen adresbalk en niets om op te slepen.
String startPath() => '';
String? takeChoice() => null;
void setPath(String path) {}
void listenFiles(void Function(List<(String, Uint8List)> files) onFiles,
    void Function(bool over) onOver) {}
