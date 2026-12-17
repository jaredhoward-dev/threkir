package com.runapp.watchwear.recording

import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/// The route's measurements the run screen draws from: its length and how
/// much of it is behind the runner. Where the runner is on the route is
/// `RouteFollower`'s answer, not this file's.
///
/// All positions are `(latitude, longitude)` in decimal degrees.
/// All distances are in metres.
object RouteMath {

    /// The route's length along its line, in metres; 0 for fewer than two points.
    fun lengthM(route: List<LatLng>): Double {
        var total = 0.0
        for (i in 0 until route.size - 1) {
            total += haversineM(route[i].lat, route[i].lng, route[i + 1].lat, route[i + 1].lng)
        }
        return total
    }

    /// How much of a route of [totalM] is behind a runner with [remainingM]
    /// to go, 0 to 1. Null when there is no route or no match on it yet, so
    /// the progress ring is drawn only for a route being followed.
    fun coveredFraction(totalM: Double, remainingM: Double?): Float? {
        if (remainingM == null || !remainingM.isFinite() || !totalM.isFinite() || totalM <= 0.0) return null
        return (1.0 - remainingM / totalM).coerceIn(0.0, 1.0).toFloat()
    }

    /// Great-circle distance in metres between two lat/lng points.
    internal fun haversineM(
        aLat: Double, aLng: Double,
        bLat: Double, bLng: Double,
    ): Double {
        val r = 6_371_000.0
        val dLat = toRad(bLat - aLat)
        val dLng = toRad(bLng - aLng)
        val a = sin(dLat / 2).pow(2.0) +
            cos(toRad(aLat)) * cos(toRad(bLat)) * sin(dLng / 2).pow(2.0)
        return r * 2 * asin(sqrt(a))
    }

    private fun toRad(deg: Double): Double = deg * PI / 180.0

    data class LatLng(val lat: Double, val lng: Double)
}
