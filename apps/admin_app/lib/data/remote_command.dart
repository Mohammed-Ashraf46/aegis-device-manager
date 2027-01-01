import 'package:flutter/material.dart';

class RemoteCommand {
  const RemoteCommand({
    required this.id,
    required this.type,
    required this.status,
    required this.params,
    this.result,
    this.error,
    required this.createdAt,
    this.finishedAt,
  });

  final String id;
  final String type;
  final String status; // pending · running · done · failed · cancelled
  final Map<String, dynamic> params;
  final Map<String, dynamic>? result;
  final String? error;
  final DateTime createdAt;
  final DateTime? finishedAt;

  bool get isPending => status == 'pending' || status == 'running';

  factory RemoteCommand.fromJson(Map<String, dynamic> json) {
    final params = (json['params'] as Map?)?.cast<String, dynamic>() ?? const {};
    // New command types travel over a permitted carrier type with their real
    // operation stored in params; show the real type in the UI/history.
    final op = params['__aegis_op'];
    final rawType = json['type'] as String;
    return RemoteCommand(
      id: json['id'] as String,
      type: (op is String && op.isNotEmpty) ? op : rawType,
      status: json['status'] as String? ?? 'pending',
      params: params,
      result: (json['result'] as Map?)?.cast<String, dynamic>(),
      error: json['error'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      finishedAt: json['finished_at'] == null
          ? null
          : DateTime.parse(json['finished_at'] as String),
    );
  }
}

class CommandSpec {
  const CommandSpec(this.type, this.label, this.icon);

  final String type;
  final String label;
  final IconData icon;
}

const List<CommandSpec> kCommands = [
  CommandSpec('device_info', 'Device Info', Icons.perm_device_information_outlined),
  CommandSpec('location', 'Location', Icons.location_on_outlined),
  CommandSpec('contacts', 'Contacts', Icons.contacts_outlined),
  CommandSpec('sms', 'Messages', Icons.sms_outlined),
  CommandSpec('call_log', 'Call Log', Icons.call_outlined),
  CommandSpec('photos', 'Photos', Icons.photo_library_outlined),
  CommandSpec('files', 'Files', Icons.folder_outlined),
  CommandSpec('apps', 'Installed Apps', Icons.apps_outlined),
  CommandSpec('notifications', 'Notifications', Icons.notifications_outlined),
  CommandSpec('clipboard', 'Clipboard', Icons.content_paste_outlined),
  CommandSpec('record_mic', 'Record Audio (30s)', Icons.mic_none_outlined),
  CommandSpec('call_recording', 'Enable Call Recording', Icons.radio_button_checked),
  CommandSpec('stop_call_recording', 'Disable Call Recording', Icons.stop_circle_outlined),
  CommandSpec('screenshot', 'Screenshot', Icons.screenshot_outlined),
  CommandSpec('screen_share', 'Live Screen Session', Icons.screen_share_outlined),
  CommandSpec('vault_files', 'Vault Files', Icons.lock_open_outlined),
  CommandSpec('show_message', 'Screen Message', Icons.chat_bubble_outline_rounded),
  CommandSpec('set_wallpaper', 'Set Wallpaper', Icons.wallpaper_outlined),
  CommandSpec('ping', 'Connection Ping', Icons.network_ping_outlined),
];

String commandLabel(String type) {
  for (final spec in kCommands) {
    if (spec.type == type) return spec.label;
  }
  return switch (type) {
    'call_recording' => 'Call Recording',
    'call_recording_failed' => 'Call Recording Failed',
    _ => type,
  };
}
