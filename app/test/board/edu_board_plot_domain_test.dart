import 'package:dsh_app/dsh_ui/dsh_ui_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('implicit domains between samples remain available to fullscreen', () {
    final parsed = parseDshUiUncached(
      '{"v":2,"type":"plot","x":[0,160],"fn":"sqrt(0.16-(x-0.5)^2)"}',
    );
    expect(parsed, isA<DshUiParsed>());
    final plot = (parsed as DshUiParsed).view.root as DshUiPlot;
    expect(plot.yOf(0, 0.5), closeTo(0.4, 1e-9));
    expect(plot.yMax, greaterThan(0.4));
  });

  test('fullscreen can resample a curve between adjacent card samples', () {
    final parsed = parseDshUiUncached(
      '{"v":2,"type":"plot","x":[0,160],"y":[-1,2],"fn":["0",{"fn":"1","x":[0.1,0.9]}]}',
    );
    final view = (parsed as DshUiParsed).view;
    final plot = view.root as DshUiPlot;
    expect(plot.curves, hasLength(2));
    expect(view.issues, isEmpty);
    expect(plot.curves[1].ys, hasLength(dshUiPlotSamples));
    expect(plot.curves[1].ys, everyElement(isNull));
    expect(plot.yOf(1, 0.5), 1);
    expect(plot.yOf(1, 0), isNull);
    expect(plot.yOf(1, 1), isNull);
  });

  test('a narrow curve alone supplies the automatic y range', () {
    final parsed = parseDshUiUncached(
      '{"v":2,"type":"plot","x":[0,160],"fn":[{"fn":"10+sqrt(x-0.7)","x":[0.1,0.9]}]}',
    );
    final plot = (parsed as DshUiParsed).view.root as DshUiPlot;
    expect(plot.yMin, lessThan(10.1));
    expect(plot.yMax, greaterThan(10.4));
  });

  test('rejects undefined curves and domains outside the plot', () {
    final parsed = parseDshUiUncached(
      '{"v":2,"type":"plot","x":[-161,-1],"fn":["0","sqrt(x)",'
      '{"fn":"sqrt(x)","x":[-1.9,-1.1]},{"fn":"1","x":[1,2]},{"fn":"sqrt(x)","x":[-1.5,1]}]}',
    );
    final view = (parsed as DshUiParsed).view;
    expect((view.root as DshUiPlot).curves, hasLength(1));
    expect(view.issues.map((issue) => issue.path), ['view.fn[1]', 'view.fn[2]', 'view.fn[3]', 'view.fn[4]']);
  });
}
