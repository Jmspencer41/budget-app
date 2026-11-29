package com.spencerplus.budget.user;

/** True while the server has no accounts yet, so the app should show the first run admin setup. */
public record SetupStatusResponse(boolean needsSetup) {}