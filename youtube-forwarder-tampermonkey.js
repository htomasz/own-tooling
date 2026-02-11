// ==UserScript==
// @name         YouTube to Yout-ube Redirector
// @namespace    http://tampermonkey.net/
// @version      1.1
// @description  FOrwarder
// @author       htomasz
// @match        *://www.youtube.com/*
// @grant        none
// @run-at       document-start
// ==/UserScript==

(function() {
    'use strict';

    function checkAndRedirect() {
        const currentUrl = window.location.href;

        // Sprawdza, czy URL zawiera "watch?v=" (strona filmu)
        // Omija przekierowanie, jeśli już jesteśmy na "yout-ube.com" (zabezpieczenie)
        if (currentUrl.includes("youtube.com/watch?v=")) {
            const newUrl = currentUrl.replace("youtube.com", "yout-ube.com");
            window.location.replace(newUrl);
        }
    }

    // 1. Sprawdź przy starcie (np. gdy wklejasz link bezpośrednio w pasek)
    checkAndRedirect();

    // 2. Nasłuchuj na zmiany nawigacji YouTube (SPA), aby obsłużyć kliknięcia w miniatury
    window.addEventListener('yt-navigate-finish', checkAndRedirect);

    // Opcjonalnie: nasłuchiwanie na zmiany w historii (dodatkowe zabezpieczenie)
    window.addEventListener('popstate', checkAndRedirect);
})();