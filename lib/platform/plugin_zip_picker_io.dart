import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';
import 'package:windows_file_picker/windows_file_picker.dart';

import 'plugin_zip_picker.dart' as standard;

Future<XFile?> pickPluginZip(String label) async {
  if (defaultTargetPlatform != TargetPlatform.windows) {
    return standard.pickPluginZip(label);
  }

  // Windows Shell may block while resolving the last folder or loading a shell
  // extension. This picker creates and shows IFileOpenDialog on a worker isolate.
  // Capture the initiating window before the worker starts so a focus change
  // cannot make another window the owner of the dialog.
  final owner = await windowManager.getId();
  final file = await FilePickerPlatform.instance.pickFile(
    dialogTitle: label,
    type: FileType.custom,
    allowedExtensions: const ['zip'],
    windowsOptions: FilePickerWindowsOptions(
      parentWindowHandle: owner,
      lockParentWindow: true,
    ),
  );
  return file?.xFile;
}
