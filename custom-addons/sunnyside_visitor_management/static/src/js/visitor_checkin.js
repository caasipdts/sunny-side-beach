/* Sunnyside Beach - Single-Step Visitor Check-in Client Helper */
(function () {
    'use strict';

    function initializeVisitorCheckin() {
        const form = document.querySelector("#visitorCheckinForm") || document.querySelector("#sunnyside_checkin_form");
        if (!form || form.dataset.initialized === '1') {
            return;
        }
        form.dataset.initialized = '1';

        const phone = form.querySelector("#phone");
        const name = form.querySelector("#name");
        const locationSelect = form.querySelector("#location_id");
        const email = form.querySelector("#email");
        const submitButton = form.querySelector("#submitBtn");
        const message = form.querySelector("#lookupMessage");
        const formAction = form.querySelector("#form_action");
        const visitorTypeInput = form.querySelector("#visitor_type");
        const toggleButtons = document.querySelectorAll(".visitor-checkin-toggle-btn");
        const newVisitorFields = document.querySelector("#newVisitorFields");
        const marketingConsent = document.querySelector("#marketingConsent");

        let isSubmitting = false;
        let currentType = (visitorTypeInput && visitorTypeInput.value) || 'new';

        function setVisitorType(type) {
            currentType = type === 'returning' ? 'returning' : 'new';
            if (visitorTypeInput) {
                visitorTypeInput.value = currentType;
            }
            toggleButtons.forEach((btn) => {
                btn.classList.toggle('active', btn.dataset.visitorType === currentType);
            });
            const isNew = currentType === 'new';
            if (newVisitorFields) {
                newVisitorFields.hidden = !isNew;
            }
            if (marketingConsent) {
                marketingConsent.hidden = !isNew;
            }
            if (formAction) {
                formAction.value = isNew ? 'register' : 'lookup';
            }
            if (submitButton) {
                submitButton.textContent = isNew ? 'Complete Check-in' : 'Check-In';
            }
            if (name) {
                name.required = isNew;
            }
            if (message) {
                message.classList.add('d-none');
                message.classList.remove('alert-danger');
            }
        }

        toggleButtons.forEach((btn) => {
            btn.addEventListener('click', () => setVisitorType(btn.dataset.visitorType));
        });
        setVisitorType(currentType);

        function validatePhone() {
            if (!phone) return false;
            const value = phone.value.trim();
            const digits = value.replace(/\D/g, "");
            const valid = /^\+?[\d\s()-]+$/.test(value) && digits.length >= 8 && digits.length <= 15;
            phone.classList.toggle("is-invalid", !valid);
            phone.toggleAttribute("aria-invalid", !valid);
            const phoneValidationMessage = document.querySelector("#phoneValidationMessage");
            if (phoneValidationMessage) {
                phoneValidationMessage.hidden = valid;
            }
            return valid;
        }

        function showBanner(text, isError) {
            if (!message) return;
            message.classList.remove('d-none', 'alert-info');
            message.classList.toggle('alert-danger', !!isError);
            message.innerHTML = isError
                ? `<div class="fw-bold">${text}</div>`
                : `<div class="fw-bold">Happy to Have You Here!</div><div class="small">${text}</div>`;
        }

        function showError(elementId, errorMsg) {
            const el = document.getElementById(elementId);
            if (el) {
                el.textContent = errorMsg;
                el.classList.remove("d-none");
            }
        }

        async function postForm(action, extraFields) {
            const formData = new FormData(form);
            formData.set("action", action);
            formData.set("is_ajax", "1");
            if (extraFields) {
                Object.entries(extraFields).forEach(([k, v]) => formData.set(k, v));
            }
            const response = await fetch("/sunnyside/check-in", {
                method: "POST",
                body: formData,
                headers: {
                    "X-Requested-With": "XMLHttpRequest",
                    "Accept": "application/json",
                },
            });
            if (!response.ok) {
                throw new Error(`HTTP Error ${response.status}`);
            }
            return response.json();
        }

        // Returning visitor: single lookup acts as the check-in itself.
        async function submitReturning() {
            const data = await postForm('lookup');
            if (data.status === 'existing') {
                renderInstantSuccess(data);
            } else if (data.status === 'new') {
                setVisitorType('new');
                showBanner("We couldn't find a profile for this number, so we've switched you to New Visitor registration.", false);
            } else {
                showBanner(data.message || "Please check the phone number entered.", true);
            }
        }

        // New visitor: validate details then register in one step.
        async function submitNew() {
            const nameVal = (name?.value || "").trim();
            if (!nameVal || nameVal.length < 2) {
                showError("name_feedback", "Please enter your name.");
                if (name) name.focus();
                return;
            }

            const locationId = locationSelect?.value;
            if (!locationId) {
                showError("location_feedback", "Please select your area or location.");
                if (locationSelect) locationSelect.focus();
                return;
            }

            const emailVal = (email?.value || "").trim();
            if (emailVal) {
                const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
                if (!emailPattern.test(emailVal)) {
                    showError("email_feedback", "Please enter a valid email address.");
                    if (email) email.focus();
                    return;
                }
            }

            const data = await postForm('register', { privacy_acknowledged: '1' });
            if (data.status === 'success') {
                renderInstantSuccess(data);
            } else if (data.status === 'validation_error' && data.errors) {
                for (const [field, msg] of Object.entries(data.errors)) {
                    showError(`${field}_feedback`, msg);
                }
            } else {
                showBanner(data.message || "An error occurred while processing registration.", true);
            }
        }

        form.addEventListener("submit", async (event) => {
            event.preventDefault();
            if (isSubmitting) return;

            if (!validatePhone()) {
                if (phone) phone.focus();
                return;
            }

            isSubmitting = true;
            if (submitButton) {
                submitButton.disabled = true;
                submitButton.dataset.origText = submitButton.textContent;
                submitButton.textContent = "Submitting...";
            }

            try {
                if (currentType === 'returning') {
                    await submitReturning();
                } else {
                    await submitNew();
                }
            } catch (err) {
                console.warn("Async submission failed, falling back to form submit:", err);
                if (formAction) {
                    formAction.value = currentType === 'returning' ? 'lookup' : 'register';
                }
                form.submit();
            } finally {
                isSubmitting = false;
                if (submitButton) {
                    submitButton.disabled = false;
                    if (submitButton.dataset.origText) {
                        submitButton.textContent = submitButton.dataset.origText;
                    }
                    setVisitorType(currentType);
                }
            }
        });

        // Render Success Card
        function renderInstantSuccess(data) {
            const wrap = document.querySelector("#wrap.visitor-checkin-page") || document.querySelector(".visitor-checkin-page") || document.querySelector(".visitor-checkin-shell");
            const visitorName = data.visitor_name || "Guest";
            const sourceVal = document.getElementById("source")?.value || "qr_code";

            if (wrap) {
                wrap.innerHTML = `
                    <main class="visitor-checkin-success-card">
                        <div class="text-center mb-3">
                            <img src="/sunnyside_visitor_management/static/src/img/sunnyside_logo.jpg"
                                 class="visitor-checkin-logo"
                                 alt="Sunny Side Logo"/>
                        </div>
                        <h1 class="visitor-checkin-title">You're Checked-In, ${visitorName}!</h1>
                        <p class="visitor-checkin-message">Enjoy your time with us! 🌴</p>
                        <a href="/sunnyside/check-in?source=${encodeURIComponent(sourceVal)}" class="btn fw-bold visitor-checkin-primary">Back to home</a>
                    </main>
                `;
            }
        }
    }

    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", initializeVisitorCheckin);
    } else {
        initializeVisitorCheckin();
    }
})();
