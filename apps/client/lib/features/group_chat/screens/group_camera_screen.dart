// Real-time in-app camera for group chats: full-screen live preview with
// correct aspect ratio, flash cycle, lens flip, pinch zoom (clamped to the
// device range), strict lifecycle handling, and a capture-preview/caption
// step. Permission flow checks status first; permanent denial surfaces an
// "Open App Settings" action instead of looping.
library;

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../group_theme.dart';

class CapturedPhoto {
  const CapturedPhoto({required this.path, this.caption = ''});

  final String path;
  final String caption;
}

/// Whether the camera controller must be released for [state].
bool shouldDisposeCameraForLifecycle(AppLifecycleState? state) =>
    state == AppLifecycleState.paused ||
    state == AppLifecycleState.inactive ||
    state == AppLifecycleState.hidden;

/// Clamp a requested zoom into the device-supported range.
double clampCameraZoom(double requested, double minZoom, double maxZoom) =>
    clampGroupValue(requested, minZoom, maxZoom);

class GroupCameraScreen extends StatefulWidget {
  const GroupCameraScreen({
    super.key,
    this.permissionStatusChecker,
    this.appSettingsOpener,
    this.galleryPicker,
  });

  /// Seam returning the final camera permission status (tests inject
  /// permanentlyDenied without platform channels).
  final Future<PermissionStatus> Function()? permissionStatusChecker;
  final Future<void> Function()? appSettingsOpener;

  /// Seam returning a gallery XFile path for the quick-pick button.
  final Future<String?> Function()? galleryPicker;

  @override
  State<GroupCameraScreen> createState() => _GroupCameraScreenState();
}

class _GroupCameraScreenState extends State<GroupCameraScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  CameraLensDirection _lens = CameraLensDirection.back;
  bool _initializing = true;
  bool _permanentlyDenied = false;
  bool _denied = false;
  String? _error;
  int _flashIndex = 0; // 0 off, 1 auto, 2 always/torch
  double _minZoom = 1;
  double _maxZoom = 1;
  double _zoom = 1;
  double _baseZoom = 1;
  bool _disposed = false;

  static const _flashModes = [FlashMode.off, FlashMode.auto, FlashMode.torch];
  static const _flashIcons = [
    Icons.flash_off_rounded,
    Icons.flash_auto_rounded,
    Icons.flash_on_rounded,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initWithPermission());
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (shouldDisposeCameraForLifecycle(state)) {
      _controller?.dispose();
      _controller = null;
      if (mounted) setState(() => _initializing = true);
    } else if (state == AppLifecycleState.resumed &&
        !_permanentlyDenied &&
        !_denied) {
      unawaited(_initCamera());
    }
  }

  Future<void> _initWithPermission() async {
    try {
      var status = widget.permissionStatusChecker != null
          ? await widget.permissionStatusChecker!()
          : await Permission.camera.status;
      if (status.isPermanentlyDenied || status.isRestricted) {
        if (mounted) {
          setState(() {
            _permanentlyDenied = true;
            _initializing = false;
          });
        }
        return;
      }
      if (!status.isGranted) {
        if (widget.permissionStatusChecker == null) {
          status = await Permission.camera.request();
        }
        if (status.isPermanentlyDenied || status.isRestricted) {
          if (mounted) {
            setState(() {
              _permanentlyDenied = true;
              _initializing = false;
            });
          }
          return;
        }
        if (!status.isGranted) {
          if (mounted) {
            setState(() {
              _denied = true;
              _initializing = false;
            });
          }
          return;
        }
      }
      await _initCamera();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'No camera available on this device.';
          _initializing = false;
        });
      }
    }
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _error = 'No camera available on this device.';
            _initializing = false;
          });
        }
        return;
      }
      final chosen = _cameras.firstWhere(
        (c) => c.lensDirection == _lens,
        orElse: () => _cameras.first,
      );
      _lens = chosen.lensDirection;
      await _controller?.dispose();
      final controller = CameraController(
        chosen,
        ResolutionPreset.high,
        enableAudio: false,
      );
      _controller = controller;
      await controller.initialize();
      try {
        _minZoom = await controller.getMinZoomLevel();
        _maxZoom = await controller.getMaxZoomLevel();
      } catch (_) {
        _minZoom = 1;
        _maxZoom = 1;
      }
      _zoom = clampCameraZoom(_zoom, _minZoom, _maxZoom);
      try {
        await controller.setFlashMode(_flashModes[_flashIndex]);
      } catch (_) {}
      if (mounted) {
        setState(() {
          _initializing = false;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'No camera available on this device.';
          _initializing = false;
        });
      }
    }
  }

  Future<void> _cycleFlash() async {
    setState(() => _flashIndex = (_flashIndex + 1) % _flashModes.length);
    try {
      await _controller?.setFlashMode(_flashModes[_flashIndex]);
    } catch (_) {}
  }

  Future<void> _flipLens() async {
    final next = _lens == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    if (!_cameras.any((c) => c.lensDirection == next)) return;
    setState(() {
      _lens = next;
      _initializing = true;
    });
    await _initCamera();
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      final shot = await controller.takePicture();
      await _openPreview(shot.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not take a photo.')),
        );
      }
    }
  }

  Future<void> _pickFromGallery() async {
    String? path =
        widget.galleryPicker != null ? await widget.galleryPicker!() : null;
    if (path == null && widget.galleryPicker == null) {
      try {
        final file = await ImagePicker().pickImage(source: ImageSource.gallery);
        path = file?.path;
      } catch (_) {
        path = null;
      }
    }
    if (path != null && path.isNotEmpty && mounted) {
      await _openPreview(path);
    }
  }

  Future<void> _openPreview(String path) async {
    final result = await Navigator.of(context).push<CapturedPhoto>(
      MaterialPageRoute<CapturedPhoto>(
        builder: (_) => CapturePreviewScreen(path: path),
      ),
    );
    if (result != null && mounted) {
      Navigator.of(context).pop(result);
    }
  }

  Future<void> _openSettings() async {
    final opener = widget.appSettingsOpener;
    try {
      if (opener != null) {
        await opener();
      } else {
        await openAppSettings();
      }
    } catch (_) {}
  }

  Widget _deniedPrompt() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline_rounded,
                color: GroupColors.subtitle, size: 40),
            const SizedBox(height: 14),
            Text(
              _permanentlyDenied
                  ? 'Camera permission is permanently denied.'
                  : 'Camera permission is required to take a photo.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: GroupColors.incomingText, fontSize: 15),
            ),
            const SizedBox(height: 16),
            if (_permanentlyDenied)
              FilledButton(
                onPressed: _openSettings,
                child: const Text('Open App Settings'),
              )
            else
              FilledButton(
                onPressed: () {
                  setState(() {
                    _denied = false;
                    _initializing = true;
                  });
                  unawaited(_initWithPermission());
                },
                child: const Text('Grant Camera Permission'),
              ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_permanentlyDenied || _denied)
            _deniedPrompt()
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: GroupColors.incomingText, fontSize: 15),
                ),
              ),
            )
          else if (_initializing || _controller == null)
            const Center(child: CircularProgressIndicator())
          else
            _preview(),
          // Top bar: close + flash cycle.
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 8,
            right: 8,
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Close camera',
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Flash',
                  icon: Icon(_flashIcons[_flashIndex], color: Colors.white),
                  onPressed: _controller == null ? null : _cycleFlash,
                ),
              ],
            ),
          ),
          if (!_permanentlyDenied && !_denied && _error == null) _bottomBar(),
        ],
      ),
    );
  }

  Widget _preview() {
    final controller = _controller!;
    return GestureDetector(
      onScaleStart: (details) => _baseZoom = _zoom,
      onScaleUpdate: (details) async {
        final next =
            clampCameraZoom(_baseZoom * details.scale, _minZoom, _maxZoom);
        if (next == _zoom) return;
        setState(() => _zoom = next);
        try {
          await controller.setZoomLevel(next);
        } catch (_) {}
      },
      // Portrait-safe full-screen preview: cover-fits the whole surface
      // (no black bars), inverting the sensor ratio for orientation.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isPortrait = constraints.maxHeight >= constraints.maxWidth;
          final reported = controller.value.aspectRatio;
          final rawRatio = reported > 0 ? reported : 4 / 3;
          final previewRatio = isPortrait
              ? (rawRatio > 1 ? 1 / rawRatio : rawRatio)
              : (rawRatio < 1 ? 1 / rawRatio : rawRatio);

          return ClipRect(
            child: SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxWidth / previewRatio,
                  child: CameraPreview(controller),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _bottomBar() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Gallery',
                icon: const Icon(Icons.photo_library_outlined,
                    color: Colors.white, size: 28),
                onPressed: _pickFromGallery,
              ),
              GestureDetector(
                onTap: _initializing ? null : _capture,
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Flip camera',
                icon: const Icon(Icons.cameraswitch_outlined,
                    color: Colors.white, size: 28),
                onPressed:
                    _cameras.length > 1 && !_initializing ? _flipLens : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Post-capture preview: retake/discard, optional caption, blue send.
class CapturePreviewScreen extends StatefulWidget {
  const CapturePreviewScreen({super.key, required this.path});

  final String path;

  @override
  State<CapturePreviewScreen> createState() => _CapturePreviewScreenState();
}

class _CapturePreviewScreenState extends State<CapturePreviewScreen> {
  final TextEditingController _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Image.file(
              File(widget.path),
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const Icon(
                Icons.broken_image_outlined,
                color: Colors.white54,
                size: 48,
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 8,
            child: IconButton(
              tooltip: 'Discard',
              icon: const Icon(Icons.close_rounded, color: Colors.white),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _caption,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Add a caption...',
                          hintStyle: const TextStyle(color: Colors.white54),
                          filled: true,
                          fillColor: Colors.white12,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: GroupColors.accent,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        tooltip: 'Send photo',
                        icon:
                            const Icon(Icons.send_rounded, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(
                          CapturedPhoto(
                            path: widget.path,
                            caption: _caption.text.trim(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
