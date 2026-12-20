import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/printer_control.dart';
import 'package:printvoyant/core/printer_status.dart';
import 'package:printvoyant/drivers/printer/moonraker/moonraker_mapper.dart';

final _api = Uri.parse('http://printer.example:7125');

/// Objects as a stock U1 reports them while idle (fields the panel uses).
MoonrakerState _u1({
  String homed = 'xyz',
  List<num> pos = const [100, 150, 10, 0],
}) => MoonrakerState()
  ..merge({
    'webhooks': {'state': 'ready'},
    'print_stats': {'state': 'standby'},
    'toolhead': {
      'extruder': 'extruder3',
      'homed_axes': homed,
      'position': pos,
      'axis_minimum': [0, 0, -6, 0],
      'axis_maximum': [271, 335, 275, 0],
    },
    'gcode_move': {'speed_factor': 1.25},
    'extruder': {'temperature': 23.0, 'target': 0.0},
    'extruder1': {'temperature': 23.0, 'target': 0.0},
    'extruder2': {'temperature': 23.0, 'target': 0.0},
    'extruder3': {'temperature': 24.0, 'target': 0.0},
    'heater_bed': {'temperature': 22.0, 'target': 60.0},
    'temperature_sensor cavity': {'temperature': 21.0},
    'fan': {'speed': 0.0},
    'fan_generic e3_fan': {'speed': 0.5},
    'fan_generic cavity_fan': {'speed': 0.0},
    'led cavity_led': {
      'color_data': [
        [0.0, 0.0, 0.0, 1.0],
      ],
    },
  })
  ..settings = {
    'extruder': {'max_temp': 300.0},
    'extruder3': {'max_temp': 300.0},
    'heater_bed': {'max_temp': 100.0},
  };

void main() {
  group('status for the panel', () {
    test('U1: light, fans per toolhead, speed, homing, position, limits', () {
      final s = _u1().toStatus(apiBase: _api);
      expect(s.lightOn, isTrue);
      expect(s.speedFactor, 1.25);
      expect(s.homedAxes, 'xyz');
      expect(s.position, [100, 150, 10]);
      expect(s.axisMax, [271, 335, 275]);
      final fans = {for (final f in s.fans) f.id: f};
      expect(fans['fan']!.toolTempId, 'extruder');
      expect(fans['e3_fan']!.toolTempId, 'extruder3');
      expect(fans['e3_fan']!.label, 'Part fan 4');
      expect(fans['e3_fan']!.speed, 0.5);
      expect(fans['cavity_fan']!.label, 'Cavity fan');
      expect(s.temps.firstWhere((t) => t.id == 'bed').maxTemp, 100);
      expect(s.temps.firstWhere((t) => t.id == 'extruder3').maxTemp, 300);
    });

    test('light off when every channel is 0; unknown without a led', () {
      final off = _u1()
        ..merge({
          'led cavity_led': {
            'color_data': [
              [0.0, 0.0, 0.0, 0.0],
            ],
          },
        });
      expect(off.toStatus(apiBase: _api).lightOn, isFalse);
      final none = MoonrakerState()
        ..merge({
          'print_stats': {'state': 'standby'},
        });
      expect(none.toStatus(apiBase: _api).lightOn, isNull);
    });

    test('subscription asks for the new fields', () {
      final sub = subscriptionFor([
        'toolhead',
        'gcode_move',
        'fan',
        'fan_generic e1_fan',
        'led cavity_led',
        'heater_fan power_fan',
      ], motion: true);
      expect(
        subscriptionFor(['toolhead'])['toolhead'],
        isNot(contains('position')),
      );
      expect(
        sub['toolhead'],
        containsAll(['homed_axes', 'position', 'axis_maximum']),
      );
      expect(sub['gcode_move'], ['speed_factor']);
      expect(sub['fan_generic e1_fan'], ['speed']);
      expect(sub['led cavity_led'], ['color_data']);
      expect(sub.containsKey('heater_fan power_fan'), isFalse);
    });
  });

  group('U1 top cover', () {
    MoonrakerState cover({bool detected = true}) => _u1()
      ..merge({
        'purifier': {'power_detected': detected, 'mode': 1},
        'fan_generic exhaust_fan': {'speed': 0.6},
        'fan_generic circulation_fan': {'speed': 0.0},
      });

    test('both fans and the mode come through', () {
      final c = cover().toStatus(apiBase: _api).topCover!;
      expect(c.exhaust.speed, 0.6);
      expect(c.recirculation.speed, 0);
      expect(c.mode, 'External circulation');
      expect(c.on, isTrue);
      expect(cover(detected: false).toStatus(apiBase: _api).topCover, isNull);
      expect(_u1().toStatus(apiBase: _api).topCover, isNull);
      expect(subscriptionFor(['purifier'])['purifier'], contains('mode'));
    });

    test('its fans use the call the screen sends, others do not', () {
      final s = cover();
      expect(s.purifierParams(const SetFan('exhaust_fan', 0.8)), {
        'fan': 'exhaust',
        'speed': 80,
      });
      expect(s.purifierParams(const SetFan('circulation_fan', 0.2)), {
        'fan': 'inner',
        'speed': 20,
      });
      expect(s.purifierParams(const SetFan('cavity_fan', 0.2)), isNull);
      expect(s.purifierParams(const MotorsOff()), isNull);
    });
  });

  group('G-code for commands', () {
    test('home all or some axes', () {
      expect(_u1().gcodeFor(const Home()), 'G28');
      expect(
        _u1().gcodeFor(const Home({MotionAxis.z, MotionAxis.x})),
        'G28 X Z',
      );
    });

    test('jog is relative and leaves the G-code state as it was', () {
      expect(
        _u1().gcodeFor(const Jog(MotionAxis.x, 10)),
        'SAVE_GCODE_STATE NAME=printvoyant_jog\nG91\nG1 X10 F6000\n'
        'RESTORE_GCODE_STATE NAME=printvoyant_jog',
      );
      expect(
        _u1().gcodeFor(const Jog(MotionAxis.z, -0.1)),
        contains('G1 Z-0.1 F600'),
      );
    });

    test('jog stops at the limit, refuses past it and before homing', () {
      final nearEnd = _u1(pos: [265, 150, 10, 0]);
      expect(
        nearEnd.gcodeFor(const Jog(MotionAxis.x, 10)),
        contains('G1 X6 F6000'),
      );
      final atEnd = _u1(pos: [271, 150, 10, 0]);
      expect(
        () => atEnd.gcodeFor(const Jog(MotionAxis.x, 10)),
        throwsA(
          isA<ControlRejected>().having(
            (e) => e.message,
            'message',
            'X is at its limit',
          ),
        ),
      );
      expect(
        () => _u1(homed: 'xy').gcodeFor(const Jog(MotionAxis.z, 1)),
        throwsA(
          isA<ControlRejected>().having(
            (e) => e.message,
            'message',
            'Home Z first',
          ),
        ),
      );
    });

    test('heater targets, within the printer\'s limits', () {
      expect(
        _u1().gcodeFor(const SetTarget('bed', 60)),
        'SET_HEATER_TEMPERATURE HEATER=heater_bed TARGET=60',
      );
      expect(
        _u1().gcodeFor(const SetTarget('extruder3', 215)),
        'SET_HEATER_TEMPERATURE HEATER=extruder3 TARGET=215',
      );
      expect(
        _u1().gcodeFor(const SetTarget('extruder', 0)),
        'SET_HEATER_TEMPERATURE HEATER=extruder TARGET=0',
      );
      expect(
        () => _u1().gcodeFor(const SetTarget('bed', 120)),
        throwsA(isA<ControlRejected>()),
      );
      expect(
        () => _u1().gcodeFor(const SetTarget('extruder7', 200)),
        throwsA(isA<ControlRejected>()),
      );
      // The U1's chamber is a sensor, not a heater.
      expect(
        () => _u1().gcodeFor(const SetTarget('chamber', 40)),
        throwsA(isA<ControlRejected>()),
      );
    });

    test('fans: the part fan by M106, the others by name', () {
      expect(_u1().gcodeFor(const SetFan('fan', 0.5)), 'M106 S128');
      expect(
        _u1().gcodeFor(const SetFan('e3_fan', 1)),
        'SET_FAN_SPEED FAN=e3_fan SPEED=1',
      );
      expect(
        _u1().gcodeFor(const SetFan('cavity_fan', 0)),
        'SET_FAN_SPEED FAN=cavity_fan SPEED=0',
      );
      expect(
        () => _u1().gcodeFor(const SetFan('nope', 1)),
        throwsA(isA<ControlRejected>()),
      );
    });

    test('Completed clears the job; the job keeps its path and toolheads', () {
      final s = _u1()
        ..merge({
          'print_stats': {'state': 'complete', 'filename': 'xmas/star.gcode'},
          'print_task_config': {
            'extruder_map_table': [0, 3, 2, 1, 0],
          },
        });
      expect(s.gcodeFor(const ClearJob()), 'SDCARD_RESET_FILE');
      final job = s.toStatus(apiBase: _api).job!;
      expect(job.fileName, 'star.gcode');
      expect(job.filePath, 'xmas/star.gcode');
      expect(job.toolMap, {0: 0, 1: 3, 2: 2, 3: 1, 4: 0});
      expect(
        subscriptionFor(['print_task_config'])['print_task_config'],
        contains('extruder_map_table'),
      );
    });

    test('objects to skip: outlines, skipped, current; EXCLUDE_OBJECT', () {
      final s = _u1()
        ..merge({
          'print_stats': {'state': 'printing', 'filename': 'menorah.gcode'},
          'exclude_object': {
            'objects': [
              {
                'name': 'MENORAH_CLASSIC.STL_ID_0_COPY_0',
                'center': [149.0, 137.8],
                'polygon': [
                  [136.5, 144.0],
                  [161.5, 144.0],
                  [149.0, 131.0],
                ],
              },
              {
                'name': 'MENORAH_MODERN.STL_ID_2_COPY_0',
                'center': [122, 157],
              },
            ],
            'excluded_objects': ['MENORAH_MODERN.STL_ID_2_COPY_0'],
            'current_object': 'MENORAH_CLASSIC.STL_ID_0_COPY_0',
          },
        });
      final objects = s.toStatus(apiBase: _api).objects;
      expect(objects.map((o) => o.label), [
        'menorah classic',
        'menorah modern',
      ]);
      expect(objects.first.outline, hasLength(3));
      expect(objects.first.center, (149.0, 137.8));
      expect(objects.first.current, isTrue);
      expect(objects.last.skipped, isTrue);
      expect(
        s.gcodeFor(const SkipObjects(['MENORAH_CLASSIC.STL_ID_0_COPY_0'])),
        'EXCLUDE_OBJECT NAME=MENORAH_CLASSIC.STL_ID_0_COPY_0',
      );
      expect(
        () => s.gcodeFor(const SkipObjects(['NOT_THERE'])),
        throwsA(isA<ControlRejected>()),
      );
      expect(
        subscriptionFor(['exclude_object'])['exclude_object'],
        contains('excluded_objects'),
      );
      expect(_u1().toStatus(apiBase: _api).objects, isEmpty);
    });

    test('offset calibration: as the U1 screen sends it, and its step', () {
      final s = _u1();
      String g(OffsetAction a, [int t = 0]) =>
          s.gcodeFor(OffsetCalibration(a, t))!;
      expect(g(OffsetAction.prestart), 'EXTRUDER_OFFSET_ACTION_PRESTART');
      expect(g(OffsetAction.heat, 2), 'EXTRUDER_OFFSET_ACTION_HEAT TOOL_ID=T2');
      expect(
        g(OffsetAction.autoClean, 1),
        'EXTRUDER_OFFSET_ACTION_AUTO_CLEAN TOOL_ID=T1 SAFE_MOVE_Y_POS=250',
      );
      expect(
        g(OffsetAction.manualClean, 3),
        'EXTRUDER_OFFSET_ACTION_MANUAL_CLEAN TOOL_ID=T3',
      );
      expect(
        g(OffsetAction.waitCool),
        'EXTRUDER_OFFSET_ACTION_WAIT_COOL TOOL_ID=T0 TEMP=140',
      );
      expect(
        g(OffsetAction.detectPlate),
        'EXTRUDER_OFFSET_ACTION_DETECT_PLATE PRESENCE=0',
      );
      expect(
        g(OffsetAction.probe, 1),
        'EXTRUDER_OFFSET_ACTION_PROBE_CALIBRATE TOOL_ID=T1',
      );
      expect(g(OffsetAction.exit), 'EXTRUDER_OFFSET_ACTION_EXIT');
      expect(() => g(OffsetAction.heat, 4), throwsA(isA<ControlRejected>()));
      s.merge({
        'extruder_offset_calibration': {'calibration_step': 'extruder1_heated'},
      });
      expect(s.toStatus(apiBase: _api).offsetStep, 'extruder1_heated');
      expect(
        subscriptionFor([
          'extruder_offset_calibration',
        ])['extruder_offset_calibration'],
        ['calibration_step'],
      );
    });

    test('bed leveling: as the U1 screen runs it, progress from bed_mesh', () {
      final homed = _u1()
        ..merge({
          'toolhead': {'homed_axes': 'xyz'},
        });
      final steps = homed.feedSteps(const LevelBed())!;
      expect(steps.first, 'M140 S55');
      expect(steps, isNot(contains('G28')));
      expect(steps.sublist(1, 3), ['T0 A0', 'DETECT_BED_PLATE PRESENCE=1']);
      expect(steps[3], contains('FINELY_CLEAN_NOZZLE_STAGE_2'));
      expect(steps[3], contains('M109 S130'));
      expect(steps[4], 'BED_MESH_CALIBRATE');
      expect(steps.last, contains('M140 S0'));
      expect(steps.last, contains('HEATER=extruder TARGET=0'));
      expect(homed.gcodeFor(const LevelBed()), isNull);

      final notHomed = _u1()
        ..merge({
          'toolhead': {'homed_axes': 'y'},
        });
      expect(notHomed.feedSteps(const LevelBed())![1], 'G28');

      final s = _u1()
        ..merge({
          'bed_mesh': {
            'progress': {
              'current_point': 57,
              'total_points': 169,
              'probe_state': 'probing',
              'preheat_total_duration': 60,
              'preheat_remaining_time': 0,
            },
          },
        });
      final p = s.toStatus(apiBase: _api).bedLevel!;
      expect(
        (p.stage, p.point, p.points, p.running),
        ('probing', 57, 169, true),
      );
      expect(_u1().toStatus(apiBase: _api).bedLevel, isNull);
      expect(subscriptionFor(['bed_mesh'])['bed_mesh'], ['progress']);
    });

    test(
      'vibration compensation: fans off, home if needed, SHAPER_CALIBRATE',
      () {
        final homed = _u1()
          ..merge({
            'toolhead': {'homed_axes': 'xyz'},
          });
        expect(homed.feedSteps(const CalibrateVibration()), [
          'M107 P2\nM107',
          'SHAPER_CALIBRATE',
          'M400',
        ]);
        final notHomed = _u1()
          ..merge({
            'toolhead': {'homed_axes': ''},
          });
        expect(notHomed.feedSteps(const CalibrateVibration())![1], 'G28');
        expect(homed.gcodeFor(const CalibrateVibration()), isNull);
      },
    );

    test('speed, light, motors', () {
      expect(_u1().gcodeFor(const SetSpeedFactor(1.5)), 'M220 S150');
      expect(
        _u1().gcodeFor(const SetLight(false)),
        'SET_LED LED=cavity_led RED=0 GREEN=0 BLUE=0 WHITE=0',
      );
      expect(
        _u1().gcodeFor(const SetLight(true)),
        'SET_LED LED=cavity_led RED=1 GREEN=1 BLUE=1 WHITE=1',
      );
      expect(_u1().gcodeFor(const MotorsOff()), 'M84');
      expect(_u1().gcodeFor(const EmergencyStop()), isNull);
    });
  });

  group('filament, as the U1 screen sends it', () {
    test('load: start, load that toolhead, stop', () {
      expect(_u1().feedSteps(const LoadFilament(0)), [
        'AUTO_FEEDING_BATCH ACTION=START',
        'AUTO_FEEDING_BATCH ACTION=DOING EXTRUDER=0 LOAD=1',
        'AUTO_FEEDING_BATCH ACTION=STOP',
      ]);
    });

    test('unload: start, prepare (heat), doing, stop', () {
      expect(_u1().feedSteps(const UnloadFilament(3)), [
        'AUTO_FEEDING_BATCH ACTION=START',
        'AUTO_FEEDING_BATCH ACTION=DOING STAGE=prepare EXTRUDER=3 UNLOAD=1',
        'AUTO_FEEDING_BATCH ACTION=DOING STAGE=doing EXTRUDER=3 UNLOAD=1',
        'AUTO_FEEDING_BATCH ACTION=STOP',
      ]);
      expect(
        () => _u1().feedSteps(const UnloadFilament(4)),
        throwsA(isA<ControlRejected>()),
      );
      expect(_u1().feedSteps(const MotorsOff()), isNull);
    });

    test('edit: type line, then colour line', () {
      expect(
        _u1().gcodeFor(
          const SetFilament(
            3,
            type: 'PLA',
            subtype: 'Silk',
            vendor: 'Generic',
            colorArgb: 0xFFF4C032,
          ),
        ),
        "SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=3 VENDOR=Generic FILAMENT_TYPE=PLA FILAMENT_SUBTYPE='Silk'\n"
        'SET_PRINT_FILAMENT_CONFIG CONFIG_EXTRUDER=3 FILAMENT_COLOR_RGBA=F4C032FF',
      );
      expect(
        _u1().gcodeFor(
          const SetFilament(0, type: 'PETG', colorArgb: 0xFF000000),
        ),
        contains("FILAMENT_TYPE=PETG FILAMENT_SUBTYPE=''"),
      );
      // Nothing from a name can break out of the quotes or add a line.
      expect(
        _u1().gcodeFor(
          const SetFilament(
            0,
            type: 'PLA',
            subtype: "x'\nM84",
            colorArgb: 0xFF000000,
          ),
        ),
        contains("FILAMENT_SUBTYPE='xM84'"),
      );
    });

    test('vendor comes through to the status', () {
      final s =
          (_u1()..merge({
                'print_task_config': {
                  'filament_exist': [true, true, true, true],
                  'filament_type': ['PLA', 'PLA', 'PLA', 'PLA'],
                  'filament_sub_type': ['', 'SnapSpeed', 'SnapSpeed', 'Silk'],
                  'filament_vendor': [
                    'Generic',
                    'Snapmaker',
                    'Snapmaker',
                    'Generic',
                  ],
                  'filament_color_rgba': [
                    '1E88E5FF',
                    'FFFFFFFF',
                    'E72F1DFF',
                    'F4C032FF',
                  ],
                },
              }))
              .toStatus(apiBase: _api);
      expect(s.tools[1].filament?.vendor, 'Snapmaker');
      expect(s.tools[3].filament?.name, 'Silk');
    });

    test(
      'loaded follows the toolhead sensor and the feeder, as the screen',
      () {
        Map<String, Object?> ch(String state) => {
          'filament_detected': true,
          'channel_state': state,
        };
        final st = _u1()
          ..merge({
            'print_task_config': {
              'filament_exist': [true, true, true, true],
              'filament_type': ['PLA', 'PLA', 'PLA', 'PLA'],
            },
            'filament_motion_sensor e0_filament': {'filament_detected': true},
            'filament_motion_sensor e1_filament': {'filament_detected': false},
            'filament_motion_sensor e2_filament': {'filament_detected': true},
            'filament_motion_sensor e3_filament': {'filament_detected': true},
            'filament_feed left': {
              'extruder0': ch('load_finish'),
              'extruder1': ch('preload_finish'),
            },
            'filament_feed right': {
              'extruder2': ch('unload_finish'),
              'extruder3': ch('load_finish'),
            },
          });
        var tools = st.toStatus(apiBase: _api).tools;
        // Sensor empty; unload finished (filament still in the head, not the
        // hot end); loaded.
        expect([for (final t in tools) t.loaded], [true, false, false, true]);
        expect(tools[2].feedStage, FeedStage.unloaded);
        expect(tools[2].filament?.type, 'PLA', reason: 'kept, as the U1 card');

        // A delta changes only channel_state; the rest of the channel stays.
        st.merge({
          'filament_feed right': {
            'extruder3': {'channel_state': 'unload_doing'},
          },
        });
        tools = st.toStatus(apiBase: _api).tools;
        expect(tools[3].feedState, 'unload_doing');
        expect(tools[3].feedStage, FeedStage.unloading);
        expect(
          (st.obj('filament_feed right')['extruder3']
              as Map)['filament_detected'],
          true,
        );
      },
    );

    test('subscribes to the sensors and feeders', () {
      final sub = subscriptionFor([
        'filament_motion_sensor e0_filament',
        'filament_feed left',
        'filament_entangle_detect e0_filament',
      ]);
      expect(sub['filament_motion_sensor e0_filament'], ['filament_detected']);
      expect(sub.containsKey('filament_feed left'), isTrue);
      expect(sub['filament_feed left'], isNull);
      expect(sub.containsKey('filament_entangle_detect e0_filament'), isFalse);
    });
  });
}
