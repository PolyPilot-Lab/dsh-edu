// Global build-time edition flag for DSH-EDU (placed in lib/state/ to satisfy
// test/arch/import_direction_test.dart). Tests verifying upstream full DSH-Go
// behavior can override [eduEditionProvider] to false.

import 'package:flutter_riverpod/flutter_riverpod.dart';

const eduEdition = bool.fromEnvironment('DSH_EDU_EDITION', defaultValue: true);

final eduEditionProvider = Provider<bool>((ref) => eduEdition);
