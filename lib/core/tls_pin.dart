import 'dart:io';

import 'package:crypto/crypto.dart';

/// Certificate pinning for printers with self-signed certificates (Bambu).
/// On first connect the certificate's SHA-256 is learned and saved; after
/// that only that certificate is accepted (trust on first use, spec §9).

String certSha256(X509Certificate cert) => sha256.convert(cert.der).toString();

/// The common name in a certificate subject such as `/CN=01S00A123456789`.
String? certCommonName(X509Certificate cert) =>
    RegExp(r'CN=([^,/]+)').firstMatch(cert.subject)?.group(1)?.trim();

/// onBadCertificate callback: accepts the pinned certificate, or any
/// certificate when nothing is pinned yet (recording what it saw).
bool Function(X509Certificate) pinChecker(String? pin, void Function(X509Certificate) seen) =>
    (cert) {
      seen(cert);
      return pin == null || pin.isEmpty || certSha256(cert) == pin;
    };

class CertificateChanged implements Exception {
  const CertificateChanged();
  @override
  String toString() => "The printer's certificate changed. If you replaced or reset the "
      'printer, remove and add it again.';
}
