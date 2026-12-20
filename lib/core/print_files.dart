// Print files stored on a printer (spec §6.3).

import 'dart:math' as math;
import 'dart:typed_data';

import 'printer_status.dart';

/// One filament a print file uses: which tool, and what the slicer expected.
class FileFilament {
  const FileFilament({
    required this.tool,
    this.type,
    this.colorArgb,
    this.grams,
  });

  /// 0-based tool (toolhead or AMS slot), as in ToolInfo.index.
  final int tool;
  final String? type;
  final int? colorArgb;
  final double? grams;
}

/// A file or folder on the printer.
class PrintFile {
  const PrintFile({
    required this.path,
    required this.name,
    this.isFolder = false,
    this.size,
    this.modified,
    this.estimate,
    this.grams,
    this.layers,
    this.height,
    this.filaments = const [],
    this.thumbnailUrl,
    this.previewUrl,
    this.image,
  });

  /// The printer's own path, relative to its file root; what startPrint
  /// and listFiles take.
  final String path;

  /// Shown to the user.
  final String name;
  final bool isFolder;
  final int? size;
  final DateTime? modified;

  /// The slicer's time estimate.
  final Duration? estimate;
  final double? grams;
  final int? layers;

  /// Object height in mm.
  final double? height;

  /// Only the filaments the print uses.
  final List<FileFilament> filaments;

  /// Small image for lists.
  final Uri? thumbnailUrl;

  /// Largest image, for the file screen.
  final Uri? previewUrl;

  /// The image itself, for printers that don't serve images by URL
  /// (Bambu: read out of the file).
  final Uint8List? image;

  PrintFile withDetails({
    Duration? estimate,
    double? grams,
    int? layers,
    double? height,
    List<FileFilament>? filaments,
    Uint8List? image,
  }) =>
      PrintFile(
        path: path,
        name: name,
        isFolder: isFolder,
        size: size,
        modified: modified,
        estimate: estimate ?? this.estimate,
        grams: grams ?? this.grams,
        layers: layers ?? this.layers,
        height: height ?? this.height,
        filaments: filaments ?? this.filaments,
        thumbnailUrl: thumbnailUrl,
        previewUrl: previewUrl,
        image: image ?? this.image,
      );
}

/// How to start a print, on printers that take more than the file
/// ([Capability.printOptions], the Snapmaker U1's Print Preferences).
class StartOptions {
  const StartOptions({
    this.toolMap = const {},
    this.bedLeveling = true,
    this.timelapse = false,
  });

  /// The file's tool (FileFilament.tool) → the printer's tool (ToolInfo.index)
  /// that prints it. Tools not in it print with their own number.
  final Map<int, int> toolMap;
  final bool bedLeveling;
  final bool timelapse;
}

/// Differences between what [filaments] expects and what the printer has
/// loaded ([tools], from PrinterStatus), for the start dialog. Empty when
/// everything matches or the printer doesn't say what is loaded.
List<String> filamentWarnings(List<FileFilament> filaments, List<ToolInfo> tools) {
  if (tools.isEmpty) return const [];
  final out = <String>[];
  for (final f in filaments) {
    final tool = tools.where((t) => t.index == f.tool).firstOrNull;
    final label = tool?.displayLabel ?? 'T${f.tool + 1}';
    final loaded = tool?.filament;
    if (tool == null) {
      out.add('The file uses $label, which this printer doesn\'t have.');
    } else if (tool.loaded == false || loaded == null) {
      out.add('$label: the file needs ${f.type ?? 'filament'}, but none is loaded.');
    } else {
      final typeDiffers = f.type != null &&
          loaded.type != null &&
          f.type!.toUpperCase() != loaded.type!.toUpperCase();
      final colourDiffers = f.colorArgb != null &&
          loaded.colorArgb != null &&
          colourDistance(f.colorArgb!, loaded.colorArgb!) > 80;
      if (typeDiffers) {
        out.add('$label: the file expects ${f.type}, ${loaded.type} is loaded.');
      } else if (colourDiffers) {
        out.add('$label: the loaded colour differs from the file\'s.');
      }
    }
  }
  return out;
}

/// Rough RGB distance (0..441); slicer and printer colours rarely match exactly.
double colourDistance(int a, int b) {
  int c(int v, int shift) => (v >> shift) & 0xFF;
  final dr = c(a, 16) - c(b, 16), dg = c(a, 8) - c(b, 8), db = c(a, 0) - c(b, 0);
  return math.sqrt(dr * dr + dg * dg + db * db);
}
