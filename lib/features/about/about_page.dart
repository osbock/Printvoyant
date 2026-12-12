// Printvoyant: watch 3D printers and their cameras.
// Copyright (C) 2026 Printvoyant contributors. GPL-3.0-or-later; see LICENSE.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

const _repoUrl = 'https://github.com/osbock/Printvoyant';
const _issuesUrl = '$_repoUrl/issues';
const _kofiUrl = 'https://ko-fi.com/baldwisdom';

/// Whether to offer the Ko-fi link. Not on iOS: the App Store only lets
/// registered charities link out for donations; a tip jar there would have
/// to be an in-app purchase.
bool get showDonate => defaultTargetPlatform != TargetPlatform.iOS;

/// "Version 0.0.4 (5)". Split-per-ABI Android builds report a version code of
/// ABI × 1000 + build (2005 for arm64), so the ABI part is dropped there.
String versionLabel(PackageInfo info, TargetPlatform platform) {
  var build = info.buildNumber;
  final code = int.tryParse(build);
  if (platform == TargetPlatform.android && code != null) {
    build = '${code % 1000}';
  }
  return build.isEmpty
      ? 'Version ${info.version}'
      : 'Version ${info.version} ($build)';
}

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        children: [
          Center(
            child: Image.asset('assets/app_icon.png', width: 96, height: 96),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text('Printvoyant', style: theme.textTheme.headlineSmall),
          ),
          const SizedBox(height: 4),
          Center(
            child: FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, snap) => Text(
                snap.hasData
                    ? versionLabel(snap.data!, defaultTargetPlatform)
                    : '',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Text(
              'Watch your 3D printers, their jobs and their cameras. Works with '
              'Klipper (Moonraker), Bambu Lab (LAN mode) and Prusa (PrusaLink).',
              textAlign: TextAlign.center,
            ),
          ),
          if (showDonate)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Card.filled(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      const Text(
                        'Printvoyant is free and open source. If it saves you a '
                        'few trips up the stairs, you can buy me a coffee.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => _open(context, _kofiUrl),
                        icon: const Icon(Icons.coffee_outlined),
                        label: const Text('Support on Ko-fi'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.code),
            title: const Text('Source code'),
            subtitle: const Text('github.com/osbock/Printvoyant'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => _open(context, _repoUrl),
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Report a problem'),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => _open(context, _issuesUrl),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licences'),
            subtitle: const Text(
              'GPL-3.0, and the open source packages it uses',
            ),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Printvoyant',
              applicationLegalese:
                  'Copyright © 2026 Printvoyant contributors.\n'
                  'GPL-3.0-or-later.',
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> _open(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok) {
      messenger.showSnackBar(SnackBar(content: Text('Could not open $url')));
    }
  }
}
