import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/printer_control.dart';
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
}
