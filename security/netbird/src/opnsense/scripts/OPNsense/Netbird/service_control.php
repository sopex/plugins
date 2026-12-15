#!/usr/local/bin/php
<?php

/*
 * Copyright (C) 2026 Konstantinos Spartalis <cspartalis@potatonetworks.com>
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice,
 *    this list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
 * INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
 * AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
 * AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
 * OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

$action = $argv[1] ?? '';
$subsystem = trim((string)($argv[2] ?? ''));

if ($action === 'carp-status') {
    require_once 'script/load_phalcon.php';
    require_once 'config.inc';
    require_once 'interfaces.inc';
    require_once 'util.inc';
    require_once 'plugins.inc.d/netbird.inc';

    echo json_encode(netbird_carp_status()) . "\n";
    exit(0);
}

if (!in_array($action, ['start', 'stop', 'restart', 'configure'], true)) {
    fwrite(STDERR, "Usage: service_control.php [start|stop|restart|configure|carp-status] [subsystem]\n");
    exit(1);
}

/* Acquire the lock before config.inc parses config.xml into the Config singleton. */
$lockHandle = fopen('/var/run/netbird_control.lock', 'c+e');
if ($lockHandle === false || !flock($lockHandle, LOCK_EX)) {
    syslog(LOG_ERR, 'netbird: failed to acquire control lock');
    if ($lockHandle !== false) {
        fclose($lockHandle);
    }
    exit(1);
}

$exitCode = 0;
try {
    require_once 'script/load_phalcon.php';
    require_once 'config.inc';
    require_once 'interfaces.inc';
    require_once 'util.inc';
    require_once 'plugins.inc.d/netbird.inc';

    $settings = new \OPNsense\Netbird\Settings();
    $enabled = !$settings->general->enable->isEmpty();
    $carp = netbird_carp_status($settings);
    $shouldRun = $enabled && $carp['allowed'];

    if ($action === 'configure' && $subsystem !== '') {
        if (!$carp['configured'] || ($carp['group'] !== null && $subsystem !== $carp['group'])) {
            $action = 'noop';
        }
    }

    switch ($action) {
        case 'noop':
            break;

        case 'stop':
            $exitCode = netbird_service_rc_stop();
            break;

        case 'start':
            if (!$enabled) {
                break;
            }
            if (!$shouldRun) {
                netbird_service_ensure_tun();
                netbird_service_log_carp_blocked($carp, 'not starting');
                break;
            }
            if (!netbird_service_ensure_tun()) {
                $exitCode = 1;
                break;
            }
            if (!netbird_service_is_running()) {
                $exitCode = netbird_service_rc_start();
            }
            break;

        case 'restart':
            $exitCode = netbird_service_rc_stop();
            if ($exitCode !== 0 || !$enabled) {
                break;
            }
            if (!$shouldRun) {
                netbird_service_ensure_tun();
                netbird_service_log_carp_blocked($carp, 'keeping stopped');
                break;
            }
            if (!netbird_service_ensure_tun()) {
                $exitCode = 1;
                break;
            }
            $exitCode = netbird_service_rc_start();
            break;

        case 'configure':
            if (!$shouldRun) {
                if (netbird_service_is_running()) {
                    if ($enabled) {
                        netbird_service_log_carp_blocked($carp, 'stopping');
                    }
                    $exitCode = netbird_service_rc_stop();
                }
                if ($enabled) {
                    netbird_service_ensure_tun();
                }
                break;
            }
            if (!netbird_service_ensure_tun()) {
                $exitCode = 1;
                break;
            }
            if (!netbird_service_is_running()) {
                if ($carp['configured']) {
                    syslog(LOG_NOTICE, sprintf(
                        'netbird: CARP VIP %s is MASTER; starting netbird',
                        $carp['group']
                    ));
                }
                $exitCode = netbird_service_rc_start();
            }
            break;
    }
} finally {
    flock($lockHandle, LOCK_UN);
    fclose($lockHandle);
}

exit($exitCode);
