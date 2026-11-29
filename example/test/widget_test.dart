import 'package:flutter_test/flutter_test.dart';
import 'package:periscopiq_flutter_example/main.dart';

void main() {
  testWidgets('shows privacy mode selector and sample event actions',
      (tester) async {
    await tester.pumpWidget(const ExampleApp());

    expect(find.text('PeriscopIQ Flutter sample'), findsOneWidget);
    expect(find.text('Zero-ID'), findsOneWidget);
    expect(find.text('Enable collection after consent'), findsOneWidget);
    expect(find.text('Record checkout'), findsOneWidget);
    expect(find.text('Open checkout route'), findsOneWidget);
  });
}
