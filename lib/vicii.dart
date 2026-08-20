import 'dart:typed_data' as type_data;

import 'package:c64_flutter/memory.dart';
import 'package:c64_flutter/raster_change_pool.dart';

import 'alarms.dart';

class Vicii {
  final type_data.ByteData _regs = type_data.ByteData(0x50);
  late final Memory memory;
  /* cycle-17 ) *8 + 32*/
  late type_data.Uint32List image;
  final RasterChangePool rasterPool = RasterChangePool();
  final type_data.Uint8List c64Buffer = type_data.Uint8List(400*284);
  late final Alarms _alarms;
  int currentRasterBorder = 0;
  int? nextLineBorderColor;
  Alarm? _vicAlarm;
  bool _frameFinished = false;
  int yReg = 0;
  int currentPosStartLine = 0;
  bool visibleVerticalRegion = false;
  int charLine = 0;
  int videoMatrixPos = 0;
  late type_data.Uint8List _charCodeBuffer;

  static const List<int> c64Colors = [
  0xFF000000, // Black
  0xFFFFFFFF, // White
  0xFF000088, // Red
  0xFFEEFFAA, // Cyan
  0xFFCC44CC, // Purple
  0xFF55CC00, // Green
  0xFFAA0000, // Blue
  0xFF77EEEE, // Yellow
  0xFF5588DD, // Orange
  0xFF004466, // Brown
  0xFF7777FF, // Light Red
  0xFF333333, // Dark Grey
  0xFF777777, // Grey
  0xFF66FFAA, // Light Green
  0xFFFF8800, // Light Blue
  0xFFBBBBBB, // Light Grey
   ];
/*
Border cycles -> 5
Border pixels -> 40
Preceding cycles -> 10
first line = 51
number of lines = 312
first vblank = 300
last vblank = 15

40 + 40 + 320

visible lines 284
 */
/*
Graph.                      |===========01020304050607080910111213141516171819202122232425262728293031323334353637383940=========

X coo. \\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\\
       1111111111111111111111111110000000000000000000000000000000000000000000000000000000000000000111111111111111111111111111111111111111
       89999aaaabbbbccccddddeeeeff0000111122223333444455556666777788889999aaaabbbbccccddddeeeeffff000011112222333344445555666677778888999
       c048c048c048c048c048c048c04048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048c048
 */

  Vicii(Alarms alarms) {
    _alarms = alarms;
    setupAlarms();
  }

  int getReg(int address) {
    return _regs.getUint8(address & 0x3f);
  }

  setReg(int address, int value) {

    switch (address & 0x3f) {
      case 0x20:
        int cycle = 63 - _vicAlarm!.getRemainingTicks();
        int posX = (cycle - 17) * 8 + 32;
        if (posX <= 0) {
          currentRasterBorder = value;
        } else if (posX > 0 && posX < 384) {
          var rasterElement = rasterPool.allocate();
          rasterElement.value = value;
          rasterElement.where = (cycle - 17) * 8 + 32;
        } else {
          nextLineBorderColor = value;
        }
        /* cycle-17 ) *8 + 32*/
        print('Process is waiting.');
      default:
        // print('Unknown status.');
    }

    _regs.setInt8(address & 0x3f, value);
  }

  setupAlarms() {
    _vicAlarm ??= _alarms.addAlarm( (remaining) => processVicAlarm(remaining));
    _vicAlarm!.setTicks(63);
  }

  bool getFrameFinished() {
    var tempFrameFinihsed = _frameFinished;
    _frameFinished = false;
    return tempFrameFinihsed;
  }

  processVicAlarm(int remaining) {
    _vicAlarm!.setTicks(63 + remaining);
    // process borders
    // Exit if v-blanking
    if (yReg >= 17 && yReg <= 300) {
      drawScanLine();
      currentPosStartLine = currentPosStartLine + 400;
    }
    currentRasterBorder = nextLineBorderColor ?? currentRasterBorder;
    nextLineBorderColor = null;
    rasterPool.clear();
    yReg++;
    if (yReg == 312) {
      _frameFinished = true;
      yReg = 0;
      currentPosStartLine = 0;
      videoMatrixPos = 0;
      charLine = 0;
    }
  }

  void drawScanLine() {
    int borderColor = _regs.getInt8(0x20);
    int backgroundColor = _regs.getInt8(0x21);
    if (yReg < 51) {
      int xs;
      if (rasterPool.count > 0) {
        for (var i = xs = 0; i < rasterPool.count; i++) {
          var xe = rasterPool.actions[i].where;
          if (xs < xe) {
            c64Buffer.fillRange(
                currentPosStartLine + xs, currentPosStartLine + xe,
                currentRasterBorder);
            xs = xe;
          }
          currentRasterBorder = rasterPool.actions[i].value;
        }
        c64Buffer.fillRange(
            currentPosStartLine + xs, currentPosStartLine + 400,
            currentRasterBorder);

      } else {
        c64Buffer.fillRange(currentPosStartLine, currentPosStartLine + 400, currentRasterBorder);
      }
      return;
    }

    visibleVerticalRegion = yReg < 251 && yReg >= 51;
    var displayEnabled = (_regs.getUint8(0x11) & 0x10) != 0 ? true : false;
    if (visibleVerticalRegion && displayEnabled) {
      if (charLine == 0) {
        _charCodeBuffer = memory.readVicRange(videoMatrixPos | 1024, 40);
      }
      int xs, i;

      for (i = xs = 0; i < rasterPool.count && rasterPool.actions[i].where < 40; i++) {
        var xe = rasterPool.actions[i].where;
        if (xs < xe) {
          c64Buffer.fillRange(
              currentPosStartLine + xs, currentPosStartLine + xe,
              currentRasterBorder);
          xs = xe;
        }
        currentRasterBorder = rasterPool.actions[i].value;
      }
      c64Buffer.fillRange(
          currentPosStartLine + xs, currentPosStartLine + 40,
          currentRasterBorder);

      c64Buffer.fillRange(currentPosStartLine + 40, currentPosStartLine + 40 + 320, backgroundColor);
      for (; i < rasterPool.count && rasterPool.actions[i].where <= 320+40; i++) {
        currentRasterBorder = rasterPool.actions[i].value;
      }

      for (xs = 320+40; i < rasterPool.count; i++) {
        int xe = rasterPool.actions[i].where;
        if (xs < xe) {
          c64Buffer.fillRange(
              currentPosStartLine + xs, currentPosStartLine + xe -1,
              currentRasterBorder);
          xs = xe;
        }
        currentRasterBorder = rasterPool.actions[i].value;
      }
      c64Buffer.fillRange(
          currentPosStartLine + xs, currentPosStartLine + 400 -1,
          currentRasterBorder);

      var charDrawPointer = currentPosStartLine + 40;
      for (var charCode in _charCodeBuffer) {
        var bitmapRow = memory.readVic((charCode << 3) | charLine | 0x1000);
        if (bitmapRow & 0x80 != 0) {
          c64Buffer[charDrawPointer] = 14;
        }
        if (bitmapRow & 0x40 != 0) {
          c64Buffer[charDrawPointer + 1] = 14;
        }
        if (bitmapRow & 0x20 != 0) {
          c64Buffer[charDrawPointer + 2] = 14;
        }
        if (bitmapRow & 0x10 != 0) {
          c64Buffer[charDrawPointer + 3] = 14;
        }
        if (bitmapRow & 0x08 != 0) {
          c64Buffer[charDrawPointer + 4] = 14;
        }
        if (bitmapRow & 0x04 != 0) {
          c64Buffer[charDrawPointer + 5] = 14;
        }
        if (bitmapRow & 0x02 != 0) {
          c64Buffer[charDrawPointer + 6] = 14;
        }
        if (bitmapRow & 0x01 != 0) {
          c64Buffer[charDrawPointer + 7] = 14;
        }
        charDrawPointer = charDrawPointer + 8;
      }

    } else {
      // process full border

      int i, xs;
      for (i = xs = 0; i < rasterPool.count; i++) {
        var xe = rasterPool.actions[i].where;
        if (xs < xe) {
          c64Buffer.fillRange(
              currentPosStartLine + xs, currentPosStartLine + xe,
              currentRasterBorder);
          xs = xe;
        }
        currentRasterBorder = rasterPool.actions[i].value;
      }
      c64Buffer.fillRange(
          currentPosStartLine + xs, currentPosStartLine + 400,
          currentRasterBorder);

    }

    if (visibleVerticalRegion) {
      charLine++;
      charLine = charLine & 7;
      if (charLine == 0) {
        videoMatrixPos = videoMatrixPos + 40;
      }
    }
  }

  void renderDisplayImage() {
    for (int i = 0; i < 400 * 284; i++) {
      image[i] = c64Colors[c64Buffer[i] & 0xf];
    }
  }
}