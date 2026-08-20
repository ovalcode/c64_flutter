import 'package:c64_flutter/raster_change.dart';

class RasterChangePool {
  final List<RasterChange> actions =
  List.generate(
    100,
        (_) => RasterChange(),
  );

  int count = 0;

  RasterChange allocate() {
    return actions[count++];
  }

  void clear() {
    count = 0;
  }
}