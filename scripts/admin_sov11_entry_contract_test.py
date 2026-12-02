from pathlib import Path
r=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
l=(r/'Features/Authentication/AdminLoginView.swift').read_text()
g=(r/'App/PPSessionRestorationGatewayView.swift').read_text()
s=(r/'Main Controllers/SplashViewController.m').read_text()
assert 'AdminEntrySeal' in l and 'AdminEntryCanvas' in l
assert 'AdminEntrySeal' in g and 'AdminEntryCanvas' in g
for x in ['state.verifyPhoneCode()', 'state.sendPhoneCode()', 'state.submit()', 'state.resetPassword()', 'state.signInWithBiometric()', 'state.signInWithApple', 'state.signInWithGoogle', 'state.rememberMe', 'state.isBusy', 'state.revealPassword']:
    assert x in l,x
for x in ['sessionStore.restoreInFlight','sessionStore.restoreCurrentSession()', 'sessionStore.signOut()', 'sessionStore.restoreDiagnostic','hasReceivedPath']:
    assert x in g,x
assert 'repeatForever' not in g and 'Timer.scheduledTimer' not in g
assert 'SOV11' in s and 'AD_LOGO' in s and 'startAnimating' in s and 'dispatch_after' not in s
f=(r/'UsersSection/UserController/PPProLoginHostingController.swift').read_text().split('private struct PPProLoginScreen: View')[1].split('private struct PPProFieldRow: View')[0]
assert 'AdminEntrySeal' in f and 'AdminEntryCanvas' in f and 'repeatForever' not in f
assert 'viewModel.submit' in f and 'viewModel.signInWithGoogle' in f and 'viewModel.useBiometricLogin' in f
print('PASS Admin SOV11 entry surface contracts')
