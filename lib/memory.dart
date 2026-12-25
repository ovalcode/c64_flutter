import 'dart:typed_data' as type_data;

import 'package:c64_flutter/cia1.dart';
import 'package:c64_flutter/tape.dart';
import 'package:c64_flutter/vicii.dart';

typedef ReadHandler = int Function(int address);
typedef WriteHandler = void Function(int address, int value);

class Memory {
  late final type_data.ByteBuffer _basicBuffer;
  late final type_data.Uint8List _basic;



  late type_data.Uint8List _character;
  late type_data.Uint8List _kernal;
  late TapeMemoryInterface _tape;
  var vicBank = 0;
  late Vicii vic;
  var _readCount = 0;
  var _kernelEnabled = true;
  var _basicEnabled = true;

  // --- 32 Configurations x 256 Pages ($00 to $FF) ---
  late final List<List<type_data.Uint8List?>> readBaseTab;
  late final List<List<int>> readOffsetTab;
  late final List<List<ReadHandler>> readTab;

  late final List<List<type_data.Uint8List?>> writeBaseTab;
  late final List<List<int>> writeOffsetTab;
  late final List<List<WriteHandler>> writeTab;

  // Active pointers mapped for the current PLA configuration
  late List<type_data.Uint8List?> _activeReadBaseTab;
  late List<int> _activeReadOffsetTab;
  late List<ReadHandler> _activeReadTab;

  // --- Active Write Tables (for current PLA configuration) ---
  late List<type_data.Uint8List?> _activeWriteBaseTab;
  late List<int> _activeWriteOffsetTab;
  late List<WriteHandler> _activeWriteTab;

  late type_data.Uint32List image;

  late final type_data.ByteBuffer _ramBuffer;
  late final type_data.Uint8List _ram;
  final type_data.ByteData _colorRam = type_data.ByteData(1024);
  final type_data.ByteData _ioUnclaimed = type_data.ByteData(4096);

  late final Cia1 cia1;

  Memory();

  void setActiveConfig(int config) {
    final int index = config & 0x1F;

    _activeReadBaseTab = readBaseTab[index];
    _activeReadOffsetTab = readOffsetTab[index];
    _activeReadTab = readTab[index];

    _activeWriteBaseTab = writeBaseTab[index];
    _activeWriteOffsetTab = writeOffsetTab[index];
    _activeWriteTab = writeTab[index];
  }

  void initializePlaTables() {
    // 1. Allocate 32 configurations, each with 256 pages
    readBaseTab = List.generate(32, (_) => List<type_data.Uint8List?>.filled(256, null), growable: false);
    readOffsetTab = List.generate(32, (_) => List<int>.filled(256, 0), growable: false);
    readTab = List.generate(32, (_) => List<ReadHandler>.filled(256, _ramRead), growable: false);

    writeBaseTab = List.generate(32, (_) => List<type_data.Uint8List?>.filled(256, null), growable: false);
    writeOffsetTab = List.generate(32, (_) => List<int>.filled(256, 0), growable: false);
    writeTab = List.generate(32, (_) => List<WriteHandler>.filled(256, _ramWrite), growable: false);

    // --- Step 1: Default Baseline (Everything is RAM) ---
    for (int config = 0; config < 32; config++) {
      for (int page = 0; page < 256; page++) {
        readBaseTab[config][page] = _ram;
        readOffsetTab[config][page] = 0; // ram[addr + 0] -> ram[addr]
        readTab[config][page] = _ramRead;

        // Write baseline
        writeBaseTab[config][page] = _ram;
        writeOffsetTab[config][page] = 0;
        writeTab[config][page] = _ramWrite;
      }
      // --- Page 0 Read Override ($0000-$00FF) ---
      // Setting base to null forces cpuRead to invoke _pageZeroRead for port line sensing ($0001)
      readBaseTab[config][0x00] = null;
      readOffsetTab[config][0x00] = 0;
      readTab[config][0x00] = _pageZeroRead;
// --- Page 0 Override for CPU Port Registers ($0000 / $0001) ---
      // Force page 0 writes to use the slow path so _pageZeroWrite catches $00/$01 changes
      writeBaseTab[config][0x00] = null;
      writeOffsetTab[config][0x00] = 0;
      writeTab[config][0x00] = _pageZeroWrite;
    }

    // --- Step 2: Setup BASIC ROM ($A000–$BFFF -> Pages $A0 to $BF) ---
    // Configs 3, 7, 11, 15 (matching VICE's c64meminit.c)
    const basicConfigs = [3, 7, 11, 15];
    for (int config in basicConfigs) {
      for (int page = 0xA0; page <= 0xBF; page++) {
        readBaseTab[config][page] = _basic;
        // Pre-subtract base address so absolute CPU address works directly:
        // basicRom[addr - 0xA000] becomes ram/rom lookup with offset
        readOffsetTab[config][page] = -0xA000;
        readTab[config][page] = _basicRead;
      }
    }

    // --- Step 3: Setup Character ROM ($D000–$DFFF -> Pages $D0 to $DF) ---
    // Configs 1, 2, 3, 9, 10, 11, 26, 27
    const charConfigs = [1, 2, 3, 9, 10, 11, 26, 27];
    for (int config in charConfigs) {
      for (int page = 0xD0; page <= 0xDF; page++) {
        readBaseTab[config][page] = _character;
        readOffsetTab[config][page] = -0xD000;
        readTab[config][page] = _charRead;
      }
    }

    // --- Step 4: Setup I/O Space ($D000–$DFFF -> Pages $D0 to $DF) ---
    // Configs 5, 6, 7, 13, 14, 15, 29, 31
    const ioConfigs = [5, 6, 7, 13, 14, 15, 29, 31];
    for (int config in ioConfigs) {
      for (int page = 0xD0; page <= 0xDF; page++) {
        readBaseTab[config][page] = null; // Forces fallback to function pointer for side-effects
        readOffsetTab[config][page] = 0;
        readTab[config][page] = _ioRead;

        // I/O Writes
        writeBaseTab[config][page] = null;
        writeOffsetTab[config][page] = 0;

        writeTab[config][page] = _ioWrite;
      }
    }

    // --- Step 5: Setup KERNAL ROM ($E000–$FFFF -> Pages $E0 to $FF) ---
    // Configs 2, 3, 6, 7, 10, 11, 14, 15, 26, 27, 30, 31
    const kernalConfigs = [2, 3, 6, 7, 10, 11, 14, 15, 26, 27, 30, 31];
    for (int config in kernalConfigs) {
      for (int page = 0xE0; page <= 0xFF; page++) {
        readBaseTab[config][page] = _kernal;
        readOffsetTab[config][page] = -0xE000;
        readTab[config][page] = _kernalRead;
      }
    }

    // Default to configuration 7 ($37: BASIC + I/O + KERNAL)
    setActiveConfig(7);

  }

  int _pageZeroRead(int addr) {
    if (addr == 1) {
      var value = _ram[addr] & 0xef;
      return value | _tape.getCassetteSense();
    }

    return _ram[addr];
  }

  void _pageZeroWrite(int addr, int value) {
    final int val = value & 0xFF;

    // 1. Always update the underlying zero-page RAM so normal
    // zero-page instructions read back the correct values.
    _ram[addr] = val;

    // 2. Intercept CPU data direction ($0000) and port data ($0001) registers
    // to instantly trigger memory banking reconfigurations and line changes.
    if (addr == 1) {
      _tape.setMotor((value & 0x20) == 0 );
      _kernelEnabled = (value & 2) != 0;
      setActiveConfig(value & 7);
    }
  }

  setCia1(Cia1 cia1) {
    this.cia1 = cia1;
  }

  setTape(TapeMemoryInterface tape) {
    _tape = tape;
  }

  setByteArray(type_data.Uint32List bytArray) {
    image = bytArray;
  }

  populateMem(type_data.ByteData basicData, type_data.ByteData characterData,
      type_data.ByteData kernalData) {
    _basic = type_data.Uint8List.view(
      basicData.buffer,
      basicData.offsetInBytes,
      basicData.lengthInBytes,
    );
    _character = type_data.Uint8List.view(
      characterData.buffer,
      characterData.offsetInBytes,
      characterData.lengthInBytes,
    );
    _kernal = type_data.Uint8List.view(
      kernalData.buffer,
      kernalData.offsetInBytes,
      kernalData.lengthInBytes,
    );
    _ramBuffer = type_data.Uint8List(65536).buffer;
    _ram = type_data.Uint8List.view(_ramBuffer);
  }

  setMem(int value, int address ) {
    address = address & 0xFFFF;
    final int page = address >> 8;
    final type_data.Uint8List? base = _activeWriteBaseTab[page];

    if (base != null) {
      // --- FAST PATH ---
      // Direct typed-array store using the precalculated page offset.
      // Page $00 has base == null so $0000/$0001 writes route to _pageZeroWrite.
      base[address + _activeWriteOffsetTab[page]] = value & 0xFF;
    } else {
      // --- SLOW PATH ---
      // Invokes _pageZeroWrite on page $00, _ioWrite on I/O pages, or other
      // specialized write handlers configured in the active PLA table.
      _activeWriteTab[page](address, value & 0xFF);
    }
  }

  int getMem(int address) {
// 1. Extract the high byte to get the 256-byte page index (0x00 to 0xFF)
    final int page = address >> 8;

    // 2. Check the fast-path base pointer for this page under the active configuration
    final type_data.Uint8List? base = _activeReadBaseTab[page];

    if (base != null) {
      // --- FAST PATH ---
      // Zero method calls, zero branches. Directly indexes RAM, BASIC, or KERNAL ROM.
      // The offset handles negative base adjustments (e.g., -0xA000 for BASIC ROM).
      return base[address + _activeReadOffsetTab[page]];
    } else {
      // --- SLOW PATH ---
      // Invokes the function pointer for Page 0 port sensing ($0001) or I/O space ($D000-$DFFF).
      return _activeReadTab[page](address);
    }
  }

  void _ioWrite(int addr, int value) {
    var addressHigh = addr >> 8;
    var addressLow = addr & 0xff;
    if (addressHigh == 0xDC) {
      cia1.setMem(addr, value);
    } else if (addressHigh == 0xD0) {
      vic.setReg(addr, value);
    } else if (addr >= 0xD800 && addr <= 0xDBFF) {
      _colorRam.setInt8(addr & 0x3FF, value);
    } else if (addr == 0xDD00) {
      vicBank = value & 3;
    } else {
      _ioUnclaimed.setInt8(addr & 0xfff, value);
    }
  }

  int readVic(int address) {
    var (storage, resolvedAddress) = _resolveVicAddress(address);
    return storage[resolvedAddress];
  }

  (type_data.Uint8List, type_data.Uint8List) readVicRange(int address, int count) {
    var (storage, resolvedAddress) = _resolveVicAddress(address);
    return (storage.buffer.asUint8List(resolvedAddress, count),
      _colorRam.buffer.asUint8List(address & 0x3FF, count));
  }

  (type_data.Uint8List, int) _resolveVicAddress(address) {
    address = address | ((~vicBank & 3) << 14);
    if (address >= 0x1000 && ((vicBank & 1) == 1)) {
      return (_character, address & 0xfff);
    }
    return (_ram, address);
  }

  type_data.ByteData getDebugSnippet()  {
    return type_data.ByteData.sublistView(_ram, 0, 512);
  }

  // --- Handlers ---
  int _ramRead(int addr) => _ram[addr];
  void _ramWrite(int addr, int value) {
    _ram[addr] = value & 0xFF;
  }
  int _basicRead(int addr) => _basic[addr - 0xA000];
  int _charRead(int addr) => _character[addr - 0xD000];
  int _kernalRead(int addr) => _kernal[addr - 0xE000];
  int _ioRead(int addr) {

    final int address = addr & 0xFFFF;

    if (address >= 0xD000 && address <= 0xD3FF) {
      // VIC-II Video Chip (repeats every 64 bytes / $40)
      return vic.getReg(address & 0x3F);
    } else if (address >= 0xD800 && address <= 0xDBFF) {
      // Color RAM (1KB nybble storage, lower 4 bits active)
      return _colorRam.getInt8(address & 0x3FF) & 0x0F;
    } else if (address >= 0xDC00 && address <= 0xDCFF) {
      // CIA 1 (repeats every 16 bytes / $10)
      return cia1.getMem(address & 0x0F);
    } else if (address == 0xDD00) {
      return (_ioUnclaimed.getInt8(address & 0xfff) & 0xfc) | vicBank;
    } else {
      return _ioUnclaimed.getInt8(address & 0xfff);
    }
  }

}
