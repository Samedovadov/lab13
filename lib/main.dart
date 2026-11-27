import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart' as permissions;

void main() {
  runApp(const PhotoDiaryApp());
}

class PhotoDiaryApp extends StatelessWidget {
  const PhotoDiaryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Narxoz Photo Journal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: const DiaryScreen(),
    );
  }
}

class DiaryEntry {
  const DiaryEntry({
    required this.photo,
    required this.caption,
    required this.time,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.altitude,
  });

  final String photo;
  final String caption;
  final DateTime time;
  final double latitude;
  final double longitude;
  final double accuracy;
  final double altitude;

  factory DiaryEntry.fromJson(Map<String, dynamic> json) {
    return DiaryEntry(
      photo: json['photo'] as String,
      caption: json['caption'] as String,
      time: DateTime.parse(json['time'] as String),
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      accuracy: (json['accuracy'] as num).toDouble(),
      altitude: (json['altitude'] as num).toDouble(),
    );
  }

  Map<String, Object> toJson() => {
    'photo': photo,
    'caption': caption,
    'time': time.toUtc().toIso8601String(),
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracy,
    'altitude': altitude,
  };
}

class DiaryScreen extends StatefulWidget {
  const DiaryScreen({super.key});

  @override
  State<DiaryScreen> createState() => _DiaryScreenState();
}

class _DiaryScreenState extends State<DiaryScreen> {
  final _picker = ImagePicker();
  final _caption = TextEditingController();

  Directory? _directory;
  List<DiaryEntry> _entries = [];
  XFile? _photo;
  Position? _position;
  DateTime? _photoTime;
  bool _loading = true;
  bool _picking = false;
  bool _locating = false;
  bool _saving = false;

  bool get _busy => _loading || _picking || _locating || _saving;

  @override
  void initState() {
    super.initState();
    _loadDiary();
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  File _file(Directory directory, String name) {
    return File('${directory.path}${Platform.pathSeparator}$name');
  }

  String _formatTime(DateTime date) {
    final local = date.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');

    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  void _message(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _loadDiary() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final index = _file(directory, 'diary.json');
      final entries = <DiaryEntry>[];

      if (await index.exists()) {
        final json = jsonDecode(await index.readAsString()) as List<dynamic>;
        entries.addAll(
          json.map((item) => DiaryEntry.fromJson(item as Map<String, dynamic>)),
        );
      }

      if (!mounted) return;
      setState(() {
        _directory = directory;
        _entries = entries;
      });

      if (Platform.isAndroid) {
        final response = await _picker.retrieveLostData();
        final files = response.files;
        if (files != null && files.isNotEmpty && mounted) {
          _setPhoto(files.first);
        } else if (response.exception != null) {
          _message('The interrupted photo selection could not be restored.');
        }
      }
    } catch (_) {
      _message(
        _directory == null
            ? 'Could not open the local diary.'
            : 'Could not restore the pending photo.',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setPhoto(XFile photo) {
    setState(() {
      _photo = photo;
      _photoTime = DateTime.now();
      _position = null;
    });
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_busy) return;
    setState(() => _picking = true);

    try {
      if (source == ImageSource.camera) {
        final status = await permissions.Permission.camera.request();

        if (!status.isGranted) {
          _message(
            'Camera permission is required to take a photo.',
            action: status.isPermanentlyDenied
                ? SnackBarAction(
                    label: 'App settings',
                    onPressed: () => permissions.openAppSettings(),
                  )
                : null,
          );
          return;
        }
      }

      if (!mounted) return;
      final photo = await _picker.pickImage(
        source: source,
        imageQuality: 80,
        maxWidth: 1080,
        requestFullMetadata: false,
      );

      if (photo != null && mounted) _setPhoto(photo);
    } catch (_) {
      _message('Could not open the camera or gallery.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _fetchGps() async {
    if (_busy || _photo == null) return;
    setState(() {
      _locating = true;
      _position = null;
    });

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _message(
          'Turn on location services and try again.',
          action: SnackBarAction(
            label: 'Location settings',
            onPressed: () => Geolocator.openLocationSettings(),
          ),
        );
        return;
      }

      var permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        if (!mounted) return;
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.deniedForever) {
        _message(
          'Allow location access in the app settings.',
          action: SnackBarAction(
            label: 'App settings',
            onPressed: () => Geolocator.openAppSettings(),
          ),
        );
        return;
      }

      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        _message('Location permission was denied.');
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );

      if (mounted) setState(() => _position = position);
    } on TimeoutException {
      _message('Could not get a location in time. Try again.');
    } catch (_) {
      _message('Could not retrieve the current location.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _saveEntry() async {
    final photo = _photo;
    final position = _position;
    final directory = _directory;

    if (_busy || photo == null || position == null || directory == null) {
      return;
    }

    final caption = _caption.text.trim();
    if (caption.isEmpty) {
      _message('Enter a caption before saving.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    final extension = RegExp(r'\.[a-zA-Z0-9]+$').stringMatch(photo.name) ?? '';
    final name = 'photo_${DateTime.now().microsecondsSinceEpoch}$extension';
    final image = _file(directory, name);
    final nextFile = _file(directory, 'diary.tmp');
    final index = _file(directory, 'diary.json');

    final entry = DiaryEntry(
      photo: name,
      caption: caption,
      time: _photoTime ?? DateTime.now(),
      latitude: position.latitude,
      longitude: position.longitude,
      accuracy: position.accuracy,
      altitude: position.altitude,
    );
    final updatedEntries = [entry, ..._entries];

    try {
      await File(photo.path).copy(image.path);
      await nextFile.writeAsString(
        jsonEncode(updatedEntries.map((item) => item.toJson()).toList()),
        flush: true,
      );
      await nextFile.rename(index.path);

      if (!mounted) return;
      _caption.clear();
      setState(() {
        _entries = updatedEntries;
        _photo = null;
        _position = null;
        _photoTime = null;
      });
      _message('Entry saved.');
    } catch (_) {
      _message('Could not save the entry. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _photoPlaceholder() {
    return const Center(child: Icon(Icons.photo_camera_outlined, size: 48));
  }

  Widget _buildEntry(DiaryEntry entry, Directory directory) {
    return Card(
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            _file(directory, entry.photo),
            width: 56,
            height: 56,
            cacheWidth: 112,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              width: 56,
              child: Icon(Icons.broken_image_outlined),
            ),
          ),
        ),
        title: Text(
          entry.caption,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${entry.latitude.toStringAsFixed(6)}, '
          '${entry.longitude.toStringAsFixed(6)}\n'
          '${_formatTime(entry.time)}',
        ),
        isThreeLine: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    final position = _position;
    final directory = _directory;
    final photoTime = _photoTime;

    return Scaffold(
      appBar: AppBar(title: const Text('Narxoz Photo Journal')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: SizedBox(
                  height: 220,
                  child: photo == null
                      ? _photoPlaceholder()
                      : Image.file(
                          File(photo.path),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Center(
                            child: Text('Photo preview unavailable.'),
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _pickPhoto(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Take Photo'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _pickPhoto(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Pick Gallery'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy || photo == null ? null : _fetchGps,
              icon: _locating
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
              label: Text(_locating ? 'Getting location...' : 'Fetch GPS'),
            ),
            if (photoTime != null) Text('Timestamp: ${_formatTime(photoTime)}'),
            if (position != null) ...[
              Text('Latitude: ${position.latitude.toStringAsFixed(6)}'),
              Text('Longitude: ${position.longitude.toStringAsFixed(6)}'),
              Text('Accuracy: ± ${position.accuracy.toStringAsFixed(1)} m'),
              Text('Altitude: ${position.altitude.toStringAsFixed(1)} m'),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _caption,
              enabled: !_saving,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Caption',
                border: OutlineInputBorder(),
              ),
            ),
            FilledButton.icon(
              onPressed:
                  _busy ||
                      photo == null ||
                      position == null ||
                      directory == null
                  ? null
                  : _saveEntry,
              icon: const Icon(Icons.save_outlined),
              label: Text(_saving ? 'Saving...' : 'Save Entry'),
            ),
            const SizedBox(height: 24),
            Text(
              'Diary Entries',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (directory == null)
              const Text('The local diary is unavailable.')
            else if (_entries.isEmpty)
              const Text('No entries yet.')
            else
              for (final entry in _entries) _buildEntry(entry, directory),
          ],
        ),
      ),
    );
  }
}
