import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:windows_file_picker/windows_file_picker.dart';

class TestWindowsZipPicker extends FilePickerPlatform {
  TestWindowsZipPicker(this.onPick);

  final Future<PlatformFile?> Function() onPick;
  static const windowHandle = 12345;

  void install() {
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = this;
    addTearDown(() => FilePickerPlatform.instance = previous);
  }

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    expect(type, FileType.custom);
    expect(allowedExtensions, ['zip']);
    expect(initialDirectory, isNull);
    final options = windowsOptions as FilePickerWindowsOptions;
    expect(options.lockParentWindow, isTrue);
    expect(options.parentWindowHandle, windowHandle);
    return onPick();
  }
}
