import 'package:flutter/material.dart';

/// Visual particle style rendered across the full-screen celebration layer.
enum CelebrationStyle {
  fireworks,
  confetti,
  tricolorRibbons,
  sparkles,
  petals,
}

/// Describes a single offline, date-triggered celebratory wish.
class CelebrationEvent {
  const CelebrationEvent({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.style,
    required this.palette,
    required this.accentColor,
    required this.icon,
    this.priority = 10,
    this.startHourIst = 0,
    this.endHourIst = 24,
    this.duration = const Duration(milliseconds: 5000),
  });

  final String id;
  final String title;
  final String subtitle;
  final CelebrationStyle style;
  final List<Color> palette;
  final Color accentColor;
  final IconData icon;

  /// Resolves overlapping events on the same IST date (higher wins).
  final int priority;

  /// Optional IST hour window: active when `startHourIst <= hour < endHourIst`.
  final int startHourIst;
  final int endHourIst;

  /// Total duration of the non-blocking celebration animation.
  final Duration duration;

  bool isActiveAtIst(DateTime istNow) {
    return istNow.hour >= startHourIst && istNow.hour < endHourIst;
  }

  CelebrationEvent copyWith({
    String? title,
    String? subtitle,
  }) {
    return CelebrationEvent(
      id: id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      style: style,
      palette: palette,
      accentColor: accentColor,
      icon: icon,
      priority: priority,
      startHourIst: startHourIst,
      endHourIst: endHourIst,
      duration: duration,
    );
  }
}
