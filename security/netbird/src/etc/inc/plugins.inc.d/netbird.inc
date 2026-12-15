<?php

/*
 * Copyright (C) 2025 Ralph Moser, PJ Monitoring GmbH
 * Copyright (C) 2025 squared GmbH
 * Copyright (C) 2025 Christopher Linn, BackendMedia IT-Services GmbH
 * Copyright (C) 2025 NetBird GmbH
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

function netbird_enabled()
{
    return !(new \OPNsense\Netbird\Settings())->general->enable->isEmpty();
}

function netbird_carp_status(?\OPNsense\Netbird\Settings $settings = null): array
{
    require_once 'interfaces.inc';
    require_once 'util.inc';

    $settings ??= new \OPNsense\Netbird\Settings();
    $carpDependOn = trim((string)$settings->general->carpDependOn);

    if ($carpDependOn === '') {
        return [
            'configured' => false,
            'allowed' => true,
            'group' => null,
            'status' => 'NONE',
        ];
    }

    $vhid = null;
    $realIf = '';
    $vip = (new \OPNsense\Interfaces\Vip())->vip->getChild($carpDependOn);
    if ($vip !== null && $vip->mode->isEqual('carp')) {
        $vhid = trim((string)$vip->vhid);
        $realIf = trim((string)get_real_interface((string)$vip->interface));
    }

    if ($vhid === null || $vhid === '' || $realIf === '') {
        return [
            'configured' => true,
            'allowed' => false,
            'group' => null,
            'status' => 'MISSING',
        ];
    }

    $group = sprintf('%s@%s', $vhid, $realIf);
    $details = legacy_interface_details($realIf);
    $status = (string)($details['carp'][$vhid]['status'] ?? 'DISABLED');

    return [
        'configured' => true,
        'allowed' => $status === 'MASTER',
        'group' => $group,
        'status' => $status,
    ];
}

function netbird_service_is_running(): bool
{
    return isvalidpid('/var/run/netbird.pid');
}

function netbird_service_ensure_tun(): bool
{
    if (does_interface_exist('wt0')) {
        return true;
    }
    if (netbird_prepare('wt0') === null) {
        syslog(LOG_ERR, 'netbird: failed to create persistent tunnel interface wt0');
        return false;
    }
    require_once 'filter.inc';
    ifgroup_setup();
    return true;
}

function netbird_service_rc_start(): int
{
    $rc = mwexecfm('/usr/local/etc/rc.d/netbird start </dev/null >/dev/null 2>&1');
    if ($rc !== 0) {
        syslog(LOG_ERR, sprintf('netbird: failed to start service (exit %d)', $rc));
    }
    return $rc;
}

function netbird_service_rc_stop(): int
{
    if (!netbird_service_is_running()) {
        return 0;
    }
    $rc = mwexecfm('/usr/local/etc/rc.d/netbird onestop </dev/null >/dev/null 2>&1');
    if ($rc !== 0) {
        syslog(LOG_ERR, sprintf('netbird: failed to stop service (exit %d)', $rc));
        return $rc;
    }
    if (netbird_service_is_running()) {
        syslog(LOG_ERR, 'netbird: service still running after stop');
        return 1;
    }
    return 0;
}

function netbird_service_log_carp_blocked(array $carp, string $verb): void
{
    if ($carp['group'] === null) {
        syslog(LOG_WARNING, sprintf(
            'netbird: configured CARP virtual IP could not be found; %s netbird',
            $verb
        ));
    } else {
        syslog(LOG_NOTICE, sprintf(
            'netbird: CARP VIP %s is %s; %s netbird',
            $carp['group'],
            $carp['status'],
            $verb
        ));
    }
}

function netbird_devices()
{
    $names = [];
    if (netbird_enabled()) {
        $names['wt0'] = [
            'descr' => 'wt0 (NetBird)',
            'ifdescr' => 'NetBird',
            'name' => 'wt0',
        ];
    }

    return [[
        'function' => 'netbird_prepare',
        'typedescr' => gettext('NetBird'),
        'type' => 'netbird',
        'pattern' => '^wt0$',
        'configurable' => false,
        'spoofmac' => false,
        'volatile' => true,
        'names' => $names,
    ]];
}

function netbird_prepare($device)
{
    if ($device === 'wt0' && netbird_enabled()) {
        if (
            !does_interface_exist($device) &&
            mwexecf('/sbin/ifconfig tun create name %s', [$device]) !== 0 &&
            !does_interface_exist($device)
        ) {
            return null;
        }
        return $device;
    }

    return null;
}

function netbird_xmlrpc_sync()
{
    return [[
        'description' => gettext('NetBird'),
        'id' => 'netbird',
        'section' => 'OPNsense.netbird.settings',
        'services' => ['netbird'],
    ]];
}

function netbird_services()
{
    $services = [];
    if (!netbird_enabled() && !isvalidpid('/var/run/netbird.pid')) {
        return $services;
    }

    $services[] = [
        'description' => gettext('NetBird'),
        'configd' => [
            'restart' => ['netbird restart'],
            'start' => ['netbird start'],
            'stop' => ['netbird stop'],
        ],
        'name' => 'netbird',
        'pidfile' => '/var/run/netbird.pid',
    ];

    return $services;
}

function netbird_configure()
{
    return [
        'netbird_sync_config' => ['netbird_configure_do']
    ];
}

function netbird_configure_do($verbose = false)
{
    service_log('Sync NetBird config...', $verbose);
    if ((new \OPNsense\Netbird\Settings())->syncConfig()) {
        service_log("done.\n", $verbose);
    } else {
        service_log("failed.\n", $verbose);
    }
}
