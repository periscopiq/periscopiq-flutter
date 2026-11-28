import 'transport.dart';

IngestTransport createTransport() => throw UnsupportedError(
      'No default HTTP transport is available on this platform. Supply an IngestTransport.',
    );
