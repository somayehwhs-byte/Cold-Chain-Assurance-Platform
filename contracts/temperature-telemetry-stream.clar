;; temperature-telemetry-stream
;; Continuous telemetry from dataloggers and BLE tags for cold chain monitoring

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_SENSOR (err u101))
(define-constant ERR_INVALID_TEMPERATURE (err u102))
(define-constant ERR_BREACH_THRESHOLD (err u103))
(define-constant ERR_SENSOR_NOT_FOUND (err u104))
(define-constant ERR_INVALID_TIMESTAMP (err u105))

;; Temperature thresholds in celsius * 100 (for precision)
(define-constant MIN_TEMP_THRESHOLD -8000) ;; -80C
(define-constant MAX_TEMP_THRESHOLD 5000)  ;; 50C
(define-constant COLD_CHAIN_MIN 200)       ;; 2C
(define-constant COLD_CHAIN_MAX 800)       ;; 8C

;; data maps and vars
(define-map sensors
    { sensor-id: (string-ascii 32) }
    {
        owner: principal,
        device-type: (string-ascii 16),
        calibration-date: uint,
        active: bool,
        location: (string-ascii 64)
    }
)

(define-map temperature-readings
    { sensor-id: (string-ascii 32), timestamp: uint }
    {
        temperature: int,
        humidity: uint,
        battery-level: uint,
        signal-strength: int,
        breach-detected: bool
    }
)

(define-map sensor-stats
    { sensor-id: (string-ascii 32) }
    {
        total-readings: uint,
        breach-count: uint,
        last-reading: uint,
        min-temp: int,
        max-temp: int,
        avg-temp: int
    }
)

(define-map breach-alerts
    { alert-id: uint }
    {
        sensor-id: (string-ascii 32),
        timestamp: uint,
        temperature: int,
        severity: (string-ascii 16),
        acknowledged: bool,
        stakeholder-notified: bool
    }
)

(define-data-var next-alert-id uint u1)
(define-data-var total-sensors uint u0)
(define-data-var total-breaches uint u0)
(define-data-var contract-active bool true)

;; private functions
(define-private (is-valid-temperature (temp int))
    (and (>= temp MIN_TEMP_THRESHOLD) (<= temp MAX_TEMP_THRESHOLD))
)

(define-private (is-cold-chain-breach (temp int))
    (or (< temp COLD_CHAIN_MIN) (> temp COLD_CHAIN_MAX))
)

(define-private (calculate-severity (temp int))
    (if (or (< temp 0) (> temp 1000))
        "critical"
        (if (or (< temp 100) (> temp 900))
            "high"
            "medium"
        )
    )
)

(define-private (update-sensor-statistics (sensor-id (string-ascii 32)) (temperature int))
    (let
        (
            (current-stats (default-to
                { total-readings: u0, breach-count: u0, last-reading: u0, min-temp: temperature, max-temp: temperature, avg-temp: temperature }
                (map-get? sensor-stats { sensor-id: sensor-id })
            ))
            (new-reading-count (+ (get total-readings current-stats) u1))
            (new-avg (/ (+ (* (get avg-temp current-stats) (to-int (get total-readings current-stats))) temperature) (to-int new-reading-count)))
        )
        (map-set sensor-stats
            { sensor-id: sensor-id }
            {
                total-readings: new-reading-count,
                breach-count: (if (is-cold-chain-breach temperature) (+ (get breach-count current-stats) u1) (get breach-count current-stats)),
                last-reading: stacks-block-height,
                min-temp: (if (< temperature (get min-temp current-stats)) temperature (get min-temp current-stats)),
                max-temp: (if (> temperature (get max-temp current-stats)) temperature (get max-temp current-stats)),
                avg-temp: new-avg
            }
        )
    )
)

(define-private (create-breach-alert (sensor-id (string-ascii 32)) (temperature int) (timestamp uint))
    (let
        (
            (alert-id (var-get next-alert-id))
            (severity (calculate-severity temperature))
        )
        (map-set breach-alerts
            { alert-id: alert-id }
            {
                sensor-id: sensor-id,
                timestamp: timestamp,
                temperature: temperature,
                severity: severity,
                acknowledged: false,
                stakeholder-notified: false
            }
        )
        (var-set next-alert-id (+ alert-id u1))
        (var-set total-breaches (+ (var-get total-breaches) u1))
        alert-id
    )
)

;; public functions
(define-public (register-sensor (sensor-id (string-ascii 32)) (device-type (string-ascii 16)) (location (string-ascii 64)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-none (map-get? sensors { sensor-id: sensor-id })) ERR_INVALID_SENSOR)
        (map-set sensors
            { sensor-id: sensor-id }
            {
                owner: tx-sender,
                device-type: device-type,
                calibration-date: stacks-block-height,
                active: true,
                location: location
            }
        )
        (var-set total-sensors (+ (var-get total-sensors) u1))
        (ok sensor-id)
    )
)

(define-public (submit-temperature-reading 
    (sensor-id (string-ascii 32)) 
    (temperature int) 
    (humidity uint) 
    (battery-level uint) 
    (signal-strength int)
    (timestamp uint))
    (let
        (
            (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
            (is-breach (is-cold-chain-breach temperature))
        )
        (asserts! (get active sensor) ERR_INVALID_SENSOR)
        (asserts! (is-valid-temperature temperature) ERR_INVALID_TEMPERATURE)
        (asserts! (> timestamp u0) ERR_INVALID_TIMESTAMP)
        
        ;; Store temperature reading
        (map-set temperature-readings
            { sensor-id: sensor-id, timestamp: timestamp }
            {
                temperature: temperature,
                humidity: humidity,
                battery-level: battery-level,
                signal-strength: signal-strength,
                breach-detected: is-breach
            }
        )
        
        ;; Update statistics
        (update-sensor-statistics sensor-id temperature)
        
        ;; Create breach alert if necessary
        (if is-breach
            (begin
                (create-breach-alert sensor-id temperature timestamp)
                (ok { reading-stored: true, breach-alert: true, alert-id: (- (var-get next-alert-id) u1) })
            )
            (ok { reading-stored: true, breach-alert: false, alert-id: u0 })
        )
    )
)

(define-read-only (get-sensor-info (sensor-id (string-ascii 32)))
    (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-temperature-reading (sensor-id (string-ascii 32)) (timestamp uint))
    (map-get? temperature-readings { sensor-id: sensor-id, timestamp: timestamp })
)

(define-read-only (get-sensor-statistics (sensor-id (string-ascii 32)))
    (map-get? sensor-stats { sensor-id: sensor-id })
)

(define-read-only (get-breach-alert (alert-id uint))
    (map-get? breach-alerts { alert-id: alert-id })
)

(define-read-only (get-contract-statistics)
    {
        total-sensors: (var-get total-sensors),
        total-breaches: (var-get total-breaches),
        next-alert-id: (var-get next-alert-id),
        contract-active: (var-get contract-active)
    }
)

(define-public (acknowledge-breach-alert (alert-id uint))
    (let
        (
            (alert (unwrap! (map-get? breach-alerts { alert-id: alert-id }) ERR_INVALID_SENSOR))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set breach-alerts
            { alert-id: alert-id }
            (merge alert { acknowledged: true })
        )
        (ok alert-id)
    )
)

(define-public (deactivate-sensor (sensor-id (string-ascii 32)))
    (let
        (
            (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set sensors
            { sensor-id: sensor-id }
            (merge sensor { active: false })
        )
        (ok sensor-id)
    )
)

(define-public (update-sensor-location (sensor-id (string-ascii 32)) (new-location (string-ascii 64)))
    (let
        (
            (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_SENSOR_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set sensors
            { sensor-id: sensor-id }
            (merge sensor { location: new-location })
        )
        (ok sensor-id)
    )
)

