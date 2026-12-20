import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:proxypin/network/bin/server.dart';
import 'package:proxypin/network/components/crazy_alpaca_rid_grabber.dart' as rid;
import 'package:proxypin/native/vpn.dart';

class CrazyAlpacaRidGrabberSetting extends StatefulWidget {
  final ProxyServer proxyServer;
  final rid.CrazyAlpacaRidGrabber grabber;

  const CrazyAlpacaRidGrabberSetting({super.key, required this.proxyServer, required this.grabber});

  @override
  State<CrazyAlpacaRidGrabberSetting> createState() => _CrazyAlpacaRidGrabberSettingState();
}

class _CrazyAlpacaRidGrabberSettingState extends State<CrazyAlpacaRidGrabberSetting> {
  late final TextEditingController _filterController;
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    _filterController = TextEditingController(text: widget.grabber.configuration.ridHostFilter);
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _filterController.dispose();
    super.dispose();
  }

  void _saveFilter() {
    widget.grabber.setHostFilter(_filterController.text);
    final filter = widget.grabber.configuration.ridHostFilter;
    _filterController.value = TextEditingValue(
      text: filter,
      selection: TextSelection.collapsed(offset: filter.length),
    );
    if (mounted) setState(() {});
  }

  Future<void> _copyRid(String rid) async {
    try {
      await widget.grabber.copyRid(rid);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('RID copied')));
      }
    } on PlatformException {
      _showCopyError();
    } on MissingPluginException {
      _showCopyError();
    }
  }

  void _showCopyError() {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not copy RID')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.grabber.configuration;
    final proxyRunning = widget.proxyServer.isRunning;
    final vpnRunning = Platform.isAndroid && Vpn.isVpnStarted;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Crazy Alpaca RID Grabber'),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ValueListenableBuilder<int>(
            valueListenable: widget.grabber.revision,
            builder: (context, _, __) => Card(
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('Auto Detect'),
                    value: config.ridAutoDetect,
                    onChanged: config.ridHostFilter.isEmpty
                        ? null
                        : (enabled) => widget.grabber.setAutoDetect(enabled),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    title: const Text('Auto Copy'),
                    value: config.ridAutoCopy,
                    onChanged: (enabled) => widget.grabber.setAutoCopy(enabled),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('WebSocket URL or host'),
                const SizedBox(height: 8),
                TextField(
                  controller: _filterController,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: 'game.example.com or wss://game.example.com/socket',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Save filter',
                      icon: const Icon(Icons.save_outlined),
                      onPressed: () {
                        _saveFilter();
                        FocusScope.of(context).unfocus();
                      },
                    ),
                  ),
                  onSubmitted: (_) => _saveFilter(),
                ),
                const SizedBox(height: 6),
                Text(
                  'Detection is restricted to this exact host. Full URLs also match their path; '
                  'query values are ignored.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Connection status', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text('Proxy: ${proxyRunning ? 'Running' : 'Stopped'}'),
                if (Platform.isAndroid) Text('VPN: ${vpnRunning ? 'Connected' : 'Disconnected'}'),
                Text('RID detection: ${config.ridAutoDetect ? 'On' : 'Off'}'),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<int>(
            valueListenable: widget.grabber.revision,
            builder: (context, _, __) {
              final current = widget.grabber.latest;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Latest RID', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 10),
                    SelectableText(current?.rid ?? 'No RID detected yet',
                        style: Theme.of(context).textTheme.headlineSmall),
                    if (current != null) ...[
                      const SizedBox(height: 6),
                      Text('${DateFormat.yMd().add_Hms().format(current.time)} · ${current.host}'),
                    ],
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: current == null ? null : () => _copyRid(current.rid),
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy RID'),
                    ),
                  ]),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<int>(
            valueListenable: widget.grabber.revision,
            builder: (context, _, __) {
              final history = widget.grabber.history;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('Detection history', style: Theme.of(context).textTheme.titleMedium)),
                      TextButton(
                        onPressed: history.isEmpty ? null : widget.grabber.clearHistory,
                        child: const Text('Clear history'),
                      ),
                    ]),
                    if (history.isEmpty)
                      const Text('No detections')
                    else
                      ...history.map((item) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(item.rid),
                            subtitle: Text('${DateFormat.yMd().add_Hms().format(item.time)} · ${item.host}'),
                            trailing: IconButton(
                              tooltip: 'Copy RID',
                              icon: const Icon(Icons.copy),
                              onPressed: () => _copyRid(item.rid),
                            ),
                          )),
                  ]),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
