import 'package:flutter/material.dart';

/// Public or private, as every surface draws it: a globe when anyone can see
/// it, a lock when only its owner can. A toggle shows what is true now and its
/// label says what a tap does.
IconData visibilityIcon({required bool isPublic}) =>
    isPublic ? Icons.public : Icons.lock_outline;
