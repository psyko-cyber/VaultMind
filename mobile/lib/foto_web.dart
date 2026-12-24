/// Nel browser il backup in una foto non c'è (`kIsWeb` ne nasconde i
/// pulsanti): questo file esiste perché `dart:io` lì non compila. Se si arriva
/// qui è un errore nostro, e si vede.
library;

import 'dart:typed_data';

import 'package:flutter/widgets.dart' show ImageProvider;

import 'foto.dart';

Never _no() => throw UnsupportedError('Backup in una foto: solo sul telefono.');

Uint8List comprimi(List<int> dati) => _no();
Uint8List? decomprimi(Uint8List dati, int massimo) => _no();
Future<void> scriviNelFile(String pixel, MisureFoto m, Uint8List corpo,
        {bool grana = false}) =>
    _no();
Future<LettoFoto> leggiDalFile(String pixel, int w, int h) => _no();
Future<void> accoda(String file, Uint8List byte) => _no();
Future<void> buttaFile(String file) => _no();
ImageProvider immagineDalFile(String file) => _no();
