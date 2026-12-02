import 'package:file_selector/file_selector.dart';

Future<XFile?> pickPluginZip(String label) => openFile(
  acceptedTypeGroups: [
    XTypeGroup(
      label: label,
      extensions: const ['zip'],
      mimeTypes: const ['application/zip', 'application/x-zip-compressed'],
      uniformTypeIdentifiers: const ['public.zip-archive'],
    ),
  ],
);
