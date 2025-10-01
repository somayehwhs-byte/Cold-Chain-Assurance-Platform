;; route-integrity-verification
;; GPS geofencing and time-at-location validation for shipping lanes

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INVALID_ROUTE (err u201))
(define-constant ERR_ROUTE_NOT_FOUND (err u202))
(define-constant ERR_INVALID_COORDINATES (err u203))
(define-constant ERR_ROUTE_VIOLATION (err u204))
(define-constant ERR_INVALID_TIMESTAMP (err u205))
(define-constant ERR_SHIPMENT_NOT_FOUND (err u206))
(define-constant ERR_WAYPOINT_NOT_FOUND (err u207))

;; Geofencing parameters
(define-constant MAX_DEVIATION_METERS u1000) ;; 1km
(define-constant MIN_WAYPOINT_TIME u300)     ;; 5 minutes
(define-constant MAX_WAYPOINT_TIME u3600)    ;; 1 hour

;; data maps and vars
(define-map approved-routes
    { route-id: (string-ascii 32) }
    {
        name: (string-ascii 64),
        origin: (string-ascii 64),
        destination: (string-ascii 64),
        max-duration: uint,
        priority: (string-ascii 16),
        active: bool,
        created-by: principal
    }
)

(define-map route-waypoints
    { route-id: (string-ascii 32), waypoint-id: uint }
    {
        latitude: int,  ;; * 1000000 for precision
        longitude: int, ;; * 1000000 for precision
        address: (string-ascii 128),
        required-stop: bool,
        min-time: uint,
        max-time: uint
    }
)

(define-map shipments
    { shipment-id: (string-ascii 32) }
    {
        route-id: (string-ascii 32),
        carrier: principal,
        start-time: uint,
        expected-arrival: uint,
        current-status: (string-ascii 32),
        temperature-compliant: bool,
        route-compliant: bool
    }
)

(define-map location-tracking
    { shipment-id: (string-ascii 32), timestamp: uint }
    {
        latitude: int,
        longitude: int,
        accuracy: uint,
        speed: uint,
        heading: uint,
        inside-geofence: bool,
        nearest-waypoint: uint
    }
)

(define-map route-violations
    { violation-id: uint }
    {
        shipment-id: (string-ascii 32),
        violation-type: (string-ascii 32),
        timestamp: uint,
        latitude: int,
        longitude: int,
        deviation-distance: uint,
        severity: (string-ascii 16),
        acknowledged: bool
    }
)

(define-map waypoint-visits
    { shipment-id: (string-ascii 32), waypoint-id: uint }
    {
        arrival-time: uint,
        departure-time: uint,
        duration: uint,
        compliant: bool,
        notes: (string-ascii 128)
    }
)

(define-data-var next-violation-id uint u1)
(define-data-var total-routes uint u0)
(define-data-var total-shipments uint u0)
(define-data-var total-violations uint u0)

;; private functions
(define-private (calculate-distance (lat1 int) (lon1 int) (lat2 int) (lon2 int))
    ;; Simplified distance calculation (Euclidean for small distances)
    ;; Returns distance in meters (approximate)
    (let
        (
            (lat-diff (- lat2 lat1))
            (lon-diff (- lon2 lon1))
            (lat-meters (/ (* lat-diff 111000) 1000000)) ;; degrees to meters
            (lon-meters (/ (* lon-diff 85000) 1000000))  ;; approx at mid-latitudes
        )
        (to-uint (sqrti (+ (* lat-meters lat-meters) (* lon-meters lon-meters))))
    )
)

(define-private (is-within-geofence (lat int) (lon int) (waypoint-lat int) (waypoint-lon int))
    (<= (calculate-distance lat lon waypoint-lat waypoint-lon) MAX_DEVIATION_METERS)
)

(define-private (find-nearest-waypoint (route-id (string-ascii 32)) (lat int) (lon int))
    ;; Simplified - returns waypoint 1 for demo
    u1
)

(define-private (calculate-violation-severity (deviation uint))
    (if (> deviation u5000)
        "critical"
        (if (> deviation u2000)
            "high"
            (if (> deviation u1000)
                "medium"
                "low"
            )
        )
    )
)

(define-private (create-route-violation 
    (shipment-id (string-ascii 32)) 
    (violation-type (string-ascii 32)) 
    (lat int) 
    (lon int) 
    (deviation uint)
    (timestamp uint))
    (let
        (
            (violation-id (var-get next-violation-id))
            (severity (calculate-violation-severity deviation))
        )
        (map-set route-violations
            { violation-id: violation-id }
            {
                shipment-id: shipment-id,
                violation-type: violation-type,
                timestamp: timestamp,
                latitude: lat,
                longitude: lon,
                deviation-distance: deviation,
                severity: severity,
                acknowledged: false
            }
        )
        (var-set next-violation-id (+ violation-id u1))
        (var-set total-violations (+ (var-get total-violations) u1))
        violation-id
    )
)

;; public functions
(define-public (create-approved-route 
    (route-id (string-ascii 32)) 
    (name (string-ascii 64)) 
    (origin (string-ascii 64)) 
    (destination (string-ascii 64)) 
    (max-duration uint) 
    (priority (string-ascii 16)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-none (map-get? approved-routes { route-id: route-id })) ERR_INVALID_ROUTE)
        (map-set approved-routes
            { route-id: route-id }
            {
                name: name,
                origin: origin,
                destination: destination,
                max-duration: max-duration,
                priority: priority,
                active: true,
                created-by: tx-sender
            }
        )
        (var-set total-routes (+ (var-get total-routes) u1))
        (ok route-id)
    )
)

(define-public (add-waypoint 
    (route-id (string-ascii 32)) 
    (waypoint-id uint) 
    (latitude int) 
    (longitude int) 
    (address (string-ascii 128)) 
    (required-stop bool)
    (min-time uint)
    (max-time uint))
    (let
        (
            (route (unwrap! (map-get? approved-routes { route-id: route-id }) ERR_ROUTE_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (and (> latitude -90000000) (< latitude 90000000)) ERR_INVALID_COORDINATES)
        (asserts! (and (> longitude -180000000) (< longitude 180000000)) ERR_INVALID_COORDINATES)
        (map-set route-waypoints
            { route-id: route-id, waypoint-id: waypoint-id }
            {
                latitude: latitude,
                longitude: longitude,
                address: address,
                required-stop: required-stop,
                min-time: min-time,
                max-time: max-time
            }
        )
        (ok waypoint-id)
    )
)

(define-public (start-shipment 
    (shipment-id (string-ascii 32)) 
    (route-id (string-ascii 32)) 
    (expected-arrival uint))
    (let
        (
            (route (unwrap! (map-get? approved-routes { route-id: route-id }) ERR_ROUTE_NOT_FOUND))
        )
        (asserts! (is-none (map-get? shipments { shipment-id: shipment-id })) ERR_INVALID_ROUTE)
        (asserts! (get active route) ERR_INVALID_ROUTE)
        (map-set shipments
            { shipment-id: shipment-id }
            {
                route-id: route-id,
                carrier: tx-sender,
                start-time: stacks-block-height,
                expected-arrival: expected-arrival,
                current-status: "in-transit",
                temperature-compliant: true,
                route-compliant: true
            }
        )
        (var-set total-shipments (+ (var-get total-shipments) u1))
        (ok shipment-id)
    )
)

(define-public (submit-location-data 
    (shipment-id (string-ascii 32)) 
    (latitude int) 
    (longitude int) 
    (accuracy uint) 
    (speed uint) 
    (heading uint)
    (timestamp uint))
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR_SHIPMENT_NOT_FOUND))
            (route-id (get route-id shipment))
            (nearest-waypoint (find-nearest-waypoint route-id latitude longitude))
            (waypoint (map-get? route-waypoints { route-id: route-id, waypoint-id: nearest-waypoint }))
        )
        (asserts! (> timestamp u0) ERR_INVALID_TIMESTAMP)
        (asserts! (and (> latitude -90000000) (< latitude 90000000)) ERR_INVALID_COORDINATES)
        (asserts! (and (> longitude -180000000) (< longitude 180000000)) ERR_INVALID_COORDINATES)
        
        (let
            (
                (inside-fence (match waypoint
                    waypoint-data (is-within-geofence latitude longitude (get latitude waypoint-data) (get longitude waypoint-data))
                    false
                ))
                (deviation (match waypoint
                    waypoint-data (calculate-distance latitude longitude (get latitude waypoint-data) (get longitude waypoint-data))
                    u0
                ))
            )
            ;; Store location data
            (map-set location-tracking
                { shipment-id: shipment-id, timestamp: timestamp }
                {
                    latitude: latitude,
                    longitude: longitude,
                    accuracy: accuracy,
                    speed: speed,
                    heading: heading,
                    inside-geofence: inside-fence,
                    nearest-waypoint: nearest-waypoint
                }
            )
            
            ;; Create violation if outside geofence
            (if (and (is-some waypoint) (not inside-fence) (> deviation MAX_DEVIATION_METERS))
                (begin
                    (create-route-violation shipment-id "geofence-violation" latitude longitude deviation timestamp)
                    (map-set shipments
                        { shipment-id: shipment-id }
                        (merge shipment { route-compliant: false })
                    )
                    (ok { location-stored: true, violation-created: true, violation-id: (- (var-get next-violation-id) u1) })
                )
                (ok { location-stored: true, violation-created: false, violation-id: u0 })
            )
        )
    )
)

(define-read-only (get-route-info (route-id (string-ascii 32)))
    (map-get? approved-routes { route-id: route-id })
)

(define-read-only (get-waypoint (route-id (string-ascii 32)) (waypoint-id uint))
    (map-get? route-waypoints { route-id: route-id, waypoint-id: waypoint-id })
)

(define-read-only (get-shipment-info (shipment-id (string-ascii 32)))
    (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-location-data (shipment-id (string-ascii 32)) (timestamp uint))
    (map-get? location-tracking { shipment-id: shipment-id, timestamp: timestamp })
)

(define-read-only (get-route-violation (violation-id uint))
    (map-get? route-violations { violation-id: violation-id })
)

(define-read-only (get-contract-statistics)
    {
        total-routes: (var-get total-routes),
        total-shipments: (var-get total-shipments),
        total-violations: (var-get total-violations),
        next-violation-id: (var-get next-violation-id)
    }
)

(define-public (acknowledge-violation (violation-id uint))
    (let
        (
            (violation (unwrap! (map-get? route-violations { violation-id: violation-id }) ERR_ROUTE_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set route-violations
            { violation-id: violation-id }
            (merge violation { acknowledged: true })
        )
        (ok violation-id)
    )
)

(define-public (complete-shipment (shipment-id (string-ascii 32)))
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR_SHIPMENT_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get carrier shipment)) ERR_UNAUTHORIZED)
        (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment { current-status: "delivered" })
        )
        (ok shipment-id)
    )
)

