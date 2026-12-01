from pathlib import Path
root=Path(__file__).resolve().parents[1]/'PurePetsAdmin'
view=(root/'App/PPSessionRestorationGatewayView.swift').read_text()
store=(root/'App/AdminAppRoot.swift').read_text()
bridge=(root/'Services/Session/PPAdminSessionBridge.m').read_text()
assert 'Timer.scheduledTimer' not in view, 'Verification stages must not be fabricated'
assert 'AppCheck_Active' not in view, 'Network connectivity is not attestation evidence'
assert 'repeatForever' not in view
assert 'sessionStore.restoreInFlight' in view
assert 'sessionStore.restoreDiagnostic' in view
assert 'sessionStore.signOut()' in view
assert 'sessionStore.restoreCurrentSession()' in view
assert 'hasReceivedPath' in view
assert '@Published private(set) var restoreInFlight' in store
assert 'guard !isSigningOut' in store
assert 'restoreDiagnostic' in store
assert 'Auth.auth().currentUser?.uid == authUserUID' in store
assert 'staffDoc.canAccessStaffWorkspace' in bridge
assert 'currentUser.uid isEqualToString:authUser.uid' in bridge
print('PASS: session gateway source safety contracts')
