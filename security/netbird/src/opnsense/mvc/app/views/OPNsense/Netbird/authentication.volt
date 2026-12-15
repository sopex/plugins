{#
 # Copyright (C) 2026 Konstantinos Spartalis <cspartalis@potatonetworks.com>
 # Copyright (C) 2025 Ralph Moser, PJ Monitoring GmbH
 # Copyright (C) 2025 squared GmbH
 # Copyright (C) 2025 Christopher Linn, BackendMedia IT-Services GmbH
 # Copyright (C) 2025 NetBird GmbH
 # All rights reserved.
 #
 # Redistribution and use in source and binary forms, with or without modification,
 # are permitted provided that the following conditions are met:
 #
 # 1.  Redistributions of source code must retain the above copyright notice,
 #     this list of conditions and the following disclaimer.
 #
 # 2.  Redistributions in binary form must reproduce the above copyright notice,
 #     this list of conditions and the following disclaimer in the documentation
 #     and/or other materials provided with the distribution.
 #
 # THIS SOFTWARE IS PROVIDED “AS IS” AND ANY EXPRESS OR IMPLIED WARRANTIES,
 # INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
 # AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
 # AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
 # OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 # SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 # INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 # CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 # ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 # POSSIBILITY OF SUCH DAMAGE.
 #}

<script>
    function updateNetBirdStatusUI(actionOutput = '', isError = false) {
        ajaxGet('/api/netbird/settings/get', {}, (settings) => {
            const isEnabled = settings?.settings?.general?.enable === '1';

            const updateUI = (isConnected, carp = null) => {
                const $connectBtn = $("#connectBtn");
                const $disconnectBtn = $("#disconnectBtn");
                const isCarpUnknown = Boolean(carp && carp.status === 'UNKNOWN');
                const isCarpStandby = Boolean(carp && carp.configured && carp.allowed === false);
                const hideActions = !isEnabled || isCarpStandby || isCarpUnknown;

                $("#netbird-actions").toggleClass("hidden", hideActions);

                let message;
                let type;
                if (!isEnabled) {
                    message = "{{ lang._('Enable NetBird first') }}";
                    type = "warning";
                } else if (isCarpUnknown) {
                    message = "{{ lang._('Unable to determine NetBird CARP status.') }}";
                    type = isError ? "danger" : "warning";
                } else if (isCarpStandby) {
                    if (carp.group) {
                        message = "{{ lang._('NetBird is in CARP standby') }}" +
                            ` (${carp.group}: ${carp.status}). ` +
                            "{{ lang._('Register this firewall before configuring CARP dependency or while it is CARP MASTER.') }}";
                        type = isError ? "danger" : "info";
                    } else {
                        message = "{{ lang._('NetBird is held stopped because the configured CARP virtual IP could not be found.') }}";
                        type = isError ? "danger" : "warning";
                    }
                } else {
                    message = isConnected
                        ? "{{ lang._('NetBird is connected') }}"
                        : "{{ lang._('NetBird is not connected') }}";
                    type = isError ? "danger" : (isConnected ? "info" : "warning");
                }

                if (actionOutput) {
                    message += "\n" + actionOutput;
                }

                $connectBtn.toggleClass("hidden", hideActions || isConnected);
                $disconnectBtn.toggleClass("hidden", hideActions || !isConnected);
                $("#authentication\\.setupKey").attr(
                    "placeholder",
                    isConnected
                        ? "{{ lang._('Registered (key cleared)') }}"
                        : "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX"
                );

                $("#status")
                    .removeClass()
                    .addClass("alert alert-" + type)
                    .css("white-space", "pre-wrap")
                    .text(message)
                    .show();
            };

            if (!isEnabled) {
                updateUI(false);
            } else {
                ajaxGet('/api/netbird/service/carpStatus', {}, (carp) => {
                    if (carp && (carp.status === 'UNKNOWN' || (carp.configured && carp.allowed === false))) {
                        updateUI(false, carp);
                        return;
                    }
                    ajaxGet('/api/netbird/service/status', {}, (svc) => {
                        if (!svc || svc.status !== 'running') {
                            updateUI(false, carp);
                            return;
                        }
                        ajaxGet('/api/netbird/status/status', {}, (data) => {
                            const isConnected = data?.management?.connected === true;
                            updateUI(isConnected, carp);
                        });
                    });
                });
            }
        });
    }

    $(document).ready(() => {
        $("#authentication\\.setupKey").attr("placeholder", "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX");
        mapDataToFormUI({
            'frmAuthentication': "/api/netbird/authentication/get"
        }).done(() => {
            updateServiceControlUI('netbird');
            updateNetBirdStatusUI();
        });

        $("#connectBtn").SimpleActionButton({
            onPreAction: () => {
                const dfObj = new $.Deferred();
                saveFormToEndpoint("/api/netbird/authentication/set", 'frmAuthentication', () => {
                    dfObj.resolve();
                }, true, () => {
                    dfObj.reject();
                });
                return dfObj;
            },
            onAction: (data) => {
                if (data?.connected) {
                    $("#authentication\\.setupKey").val("");
                }
                const output = data?.connected ? '' : (data?.result || '');
                updateServiceControlUI('netbird');
                updateNetBirdStatusUI(output, !data?.connected);
            }
        });

        $("#disconnectBtn").SimpleActionButton({
            onAction: (data) => {
                const output = (data?.result && data.result !== 'OK') ? data.result : '';
                updateServiceControlUI('netbird');
                updateNetBirdStatusUI(output, data?.disconnected === false);
            }
        });
    });
</script>

<div class="alert hidden" role="alert" id="status"></div>
<div class="content-box">
    {{ partial("layout_partials/base_form",['fields':authenticationForm,'id':'frmAuthentication']) }}
</div>
<section class="page-content-main hidden" id="netbird-actions">
    <div class="content-box">
        <div class="col-md-12">
            <br/>
            <button class="btn btn-primary hidden" id="connectBtn"
                data-endpoint="/api/netbird/authentication/up"
                data-label="{{ lang._('Connect') }}"
                data-error-title="{{ lang._('Error connecting NetBird') }}"
                type="button"
            ></button>
            <button class="btn btn-primary hidden" id="disconnectBtn"
                data-endpoint="/api/netbird/authentication/down"
                data-label="{{ lang._('Disconnect') }}"
                data-error-title="{{ lang._('Error disconnecting NetBird') }}"
                type="button"
            ></button>
            <br/><br/>
        </div>
    </div>
</section>
