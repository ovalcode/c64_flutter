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
  late type_data.Uint8List _colorRamBuffer;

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
    if (address == 0x12) {
      return yReg & 0xFF;
    } else {
      return _regs.getUint8(address & 0x3f);
    }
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
        var screenMemBase = (_regs.getInt8(0x18) & 0xf0) << 6;
        var result = memory.readVicRange(videoMatrixPos | screenMemBase, 40);
        _charCodeBuffer = result.$1;
        _colorRamBuffer = result.$2;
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

      if ((_regs.getInt8(0x11) & 0x20) == 0) {
        c64Buffer.fillRange(
            currentPosStartLine + 40, currentPosStartLine + 40 + 320,
            backgroundColor);
      }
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

      var bitmapMode = (_regs.getInt8(0x11) & 0x20) != 0;
      var multiColorMode = (_regs.getInt8(0x16) & 0x10) != 0;

      if (!bitmapMode) {
        drawStandardTextLine();
      } else if (bitmapMode && !multiColorMode) {
        drawBitmapModeLine();
      } else if (bitmapMode && multiColorMode) {
        drawBitmapMcmModeLine();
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

  void drawStandardTextLine() {
    var charDrawPointer = currentPosStartLine + 40;
    for (int i = 0; i < _charCodeBuffer.length; i++) {
      int charCode = _charCodeBuffer[i];
      int colorCode = _colorRamBuffer[i];
      var bitmapRow = memory.readVic((charCode << 3) | charLine | 0x1000);
      if (bitmapRow & 0x80 != 0) {
        c64Buffer[charDrawPointer] = colorCode;
      }
      if (bitmapRow & 0x40 != 0) {
        c64Buffer[charDrawPointer + 1] = colorCode;
      }
      if (bitmapRow & 0x20 != 0) {
        c64Buffer[charDrawPointer + 2] = colorCode;
      }
      if (bitmapRow & 0x10 != 0) {
        c64Buffer[charDrawPointer + 3] = colorCode;
      }
      if (bitmapRow & 0x08 != 0) {
        c64Buffer[charDrawPointer + 4] = colorCode;
      }
      if (bitmapRow & 0x04 != 0) {
        c64Buffer[charDrawPointer + 5] = colorCode;
      }
      if (bitmapRow & 0x02 != 0) {
        c64Buffer[charDrawPointer + 6] = colorCode;
      }
      if (bitmapRow & 0x01 != 0) {
        c64Buffer[charDrawPointer + 7] = colorCode;
      }
      charDrawPointer = charDrawPointer + 8;
    }
  }

  void drawBitmapModeLine () {
    var charDrawPointer = currentPosStartLine + 40;
    var bitmapOffset = (_regs.getInt8(0x18) & 8) == 8 ? 0x2000 : 0;
    for (int i = 0, currentBlock = videoMatrixPos; i < _charCodeBuffer.length; i++, currentBlock++) {
      int charCode = _charCodeBuffer[i];
      int foregroundColor = charCode >> 4;
      int backgroundColor = charCode & 0xf;
      var bitmapRow = memory.readVic((currentBlock << 3) | charLine | bitmapOffset);
      c64Buffer[charDrawPointer] = (bitmapRow & 0x80 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 1] = (bitmapRow & 0x40 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 2] = (bitmapRow & 0x20 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 3] = (bitmapRow & 0x10 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 4] = (bitmapRow & 0x8 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 5] = (bitmapRow & 0x4 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 6] = (bitmapRow & 0x2 != 0) ? foregroundColor : backgroundColor;
      c64Buffer[charDrawPointer + 7] = (bitmapRow & 0x1 != 0) ? foregroundColor : backgroundColor;

      charDrawPointer = charDrawPointer + 8;
    }
  }

  void drawBitmapMcmModeLine () {
    var charDrawPointer = currentPosStartLine + 40;
    var bitmapOffset = (_regs.getInt8(0x18) & 8) == 8 ? 0x2000 : 0;
    // %00 uses the global background color register ($D021)
    int globalBgColor = _regs.getInt8(0x21) & 0x0f;

    for (int i = 0, currentBlock = videoMatrixPos; i < _charCodeBuffer.length; i++, currentBlock++) {
      int charCode = _charCodeBuffer[i];
      // Extract the two nibbles from Screen RAM for this 8x8 block
      int color0 = charCode >> 4;       // High nibble -> maps to code %01
      int color1 = charCode & 0x0f;     // Low nibble  -> maps to code %10
      int color2 = _colorRamBuffer[i];

      var bitmapRow = memory.readVic((currentBlock << 3) | charLine | bitmapOffset);

      int resolvedColor;

      // Pair 1 (Bits 7-6)
      resolvedColor = _resolveMultiColorColor((bitmapRow >> 6) & 0x03, globalBgColor, color0, color1, color2);
      c64Buffer[charDrawPointer]     = resolvedColor;
      c64Buffer[charDrawPointer + 1] = resolvedColor;

      // Pair 2 (Bits 5-4)
      resolvedColor = _resolveMultiColorColor((bitmapRow >> 4) & 0x03, globalBgColor, color0, color1, color2);
      c64Buffer[charDrawPointer + 2]     = resolvedColor;
      c64Buffer[charDrawPointer + 3] = resolvedColor;

      // Pair 3 (Bits 3-2)
      resolvedColor = _resolveMultiColorColor((bitmapRow >> 2) & 0x03, globalBgColor, color0, color1, color2);
      c64Buffer[charDrawPointer + 4]     = resolvedColor;
      c64Buffer[charDrawPointer + 5] = resolvedColor;

      // Pair 4 (Bits 1-0)
      resolvedColor = _resolveMultiColorColor((bitmapRow >> 0) & 0x03, globalBgColor, color0, color1, color2);
      c64Buffer[charDrawPointer + 6]     = resolvedColor;
      c64Buffer[charDrawPointer + 7] = resolvedColor;

      charDrawPointer = charDrawPointer + 8;
    }
  }

  int _resolveMultiColorColor(int pair, int bg0, int c0, int c1, int c2) {
    switch (pair) {
      case 0: return bg0; // %00: Global background ($D021)
      case 1: return c0;  // %01: Screen RAM high nibble
      case 2: return c1;  // %10: Screen RAM low nibble
      case 3: return c2;  // %11: Color RAM lower nibble
      default: return 0;
    }
  }

  void renderDisplayImage() {
    for (int i = 0; i < 400 * 284; i++) {
      image[i] = c64Colors[c64Buffer[i] & 0xf];
    }
  }
}