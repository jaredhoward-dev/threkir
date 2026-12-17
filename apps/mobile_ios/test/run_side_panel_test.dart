// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/run_side_panel.dart';

void main() {
  test('the stats panel stands beside the map only on a phone on its side', () {
    double width(double w, double h) =>
        runSidePanelWidth(BoxConstraints.tight(Size(w, h)));
    expect(width(360, 560), 0);
    expect(width(800, 600), 0, reason: 'a tablet has the height');
    expect(width(500, 280), 0, reason: 'no map would be left beside it');
    expect(width(592, 280), 320);
    expect(width(752, 280), 320);
    expect(width(900, 400), closeTo(378, 0.01));
  });
}
