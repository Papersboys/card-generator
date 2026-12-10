import Foundation
import Security

final class MockProtocol:URLProtocol {
    static var calls:[URLRequest]=[]
    static var revokeRefresh=false
    static var rejectCreate=false
    static var emptyList=false
    static var requestStatus="approved"
    static var force401=false
    static var pollCount=0
    static var profileUnavailable=false
    static var profileID="user_mock"
    static var profileEmail="example@example.com"
    static var methodBody:[String:Any]=[:]
    static var transactionForbidden=false
    static var rejectMethodUpdate=false
    static var rejectCancel=false
    static var terminalCancel=false
    static var conflictCancel=false
    static var failTerminalRefresh=false
    static var lastCreateBody:[String:Any]=[:]
    static var lastDeviceScope:String?
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading() {
        Self.calls.append(request)
        let path=request.url!.path
        if path=="/userinfo" && Self.profileUnavailable {
            client?.urlProtocol(self,didFailWithError:NSError(domain:NSURLErrorDomain,code:NSURLErrorNotConnectedToInternet));return
        }
        var status=200
        var payload:[String:Any]=[:]
        if path=="/device/code" {
            var bytes=request.httpBody ?? Data()
            if bytes.isEmpty,let stream=request.httpBodyStream {
                stream.open();defer{stream.close()};var buffer=[UInt8](repeating:0,count:4096)
                while true {let n=stream.read(&buffer,maxLength:buffer.count);if n<=0 {break};bytes.append(contentsOf:buffer.prefix(n))}
            }
            let wire=String(data:bytes,encoding:.utf8) ?? ""
            Self.lastDeviceScope=URLComponents(string:"https://example.com/?"+wire)?.queryItems?.first(where:{$0.name=="scope"})?.value
            payload=["device_code":"mock_device","user_code":"MOCK PHRASE","verification_uri":"https://app.link.com/login","expires_in":600,"interval":1]
        } else if path=="/device/token" {
            if Self.revokeRefresh {status=400;payload=["message":"refresh_token is not active: status: revoked"]}
            else {payload=["access_token":"MOCK_NEW","refresh_token":"MOCK_REFRESH","expires_in":3600]}
        } else if Self.force401 && request.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_OLD" {
            status=401;payload=["error":["message":"Expired"]]
        } else {
            precondition(request.value(forHTTPHeaderField:"Authorization")?.hasPrefix("Bearer MOCK_")==true)
            switch path {
            case "/userinfo":payload=["id":Self.profileID,"name":"Example User","email":Self.profileEmail]
            case "/payment-details": payload=["payment_details":[["id":"csmrpd_mock","card_details":["brand":"visa","last4":"4242"]]]]
            case "/payment-details/csmrpd_mock":
                var bytes=request.httpBody ?? Data()
                if bytes.isEmpty,let stream=request.httpBodyStream {stream.open();defer{stream.close()};var buffer=[UInt8](repeating:0,count:4096);while true {let n=stream.read(&buffer,maxLength:buffer.count);if n<=0 {break};bytes.append(contentsOf:buffer.prefix(n))}}
                Self.methodBody=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any] ?? [:]
                if Self.rejectMethodUpdate {status=400;payload=["message":"Mock update rejected"]}
                else {payload=["id":"csmrpd_mock","nickname":Self.methodBody["nickname"] ?? "","is_default":Self.methodBody["is_default"] ?? false,"card_details":["brand":"visa","last4":"4242"]]}
            case "/transactions":
                if Self.transactionForbidden {status=403;payload=["message":"Missing transaction permissions"]}
                else {
                    let more=URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems?.contains(where:{$0.name=="starting_after"}) == true
                    payload=["data":[["id":more ? "txn_second" : "txn_first","source_id":NSNull(),"amount":-1500,"currency":"usd","created_date":"2026-10-20","description":"Example merchant","origin":"link","status":"posted"]],"has_more":!more]
                }
            case "/spend_requests":
                if request.httpMethod=="POST" {
                    var body=request.httpBody ?? Data()
                    if body.isEmpty,let stream=request.httpBodyStream {
                        stream.open();defer{stream.close()};var buffer=[UInt8](repeating:0,count:4096)
                        while true {let length=stream.read(&buffer,maxLength:buffer.count);if length<=0 {break};body.append(contentsOf:buffer.prefix(length))}
                    }
                    Self.lastCreateBody=(try? JSONSerialization.jsonObject(with:body)) as? [String:Any] ?? [:]
                    if Self.rejectCreate {status=400;payload=["error":["message":"Mock creation rejected"]]}
                    else {payload=["id":"lsrq_mock","status":Self.requestStatus,"approval_url":"https://app.link.com/activity/approve/lsrq_mock"]}}
                else {payload=["data":Self.emptyList ? [] : [["id":"lsrq_mock","status":"approved"]]]}
            case "/spend_requests/lsrq_mock":
                if Self.failTerminalRefresh {status=503;payload=["message":"Mock refresh failed"];break}
                payload=["id":"lsrq_mock","status":Self.requestStatus,"card":["number":"MOCK_NUMBER","cvc":"MOCK_CVC","exp_month":12,"exp_year":2030]]
            case "/spend_requests/lsrq_mock/request_approval":
                precondition(request.httpMethod=="POST");Self.requestStatus="pending_approval";payload=["id":"lsrq_mock","approval_link":"https://app.link.com/activity/approve/lsrq_mock"]
            case "/spend_requests/lsrq_mock/cancel":
                if Self.terminalCancel {status=409;Self.requestStatus="expired";payload=["message":"Spend request is in a terminal state and cannot be canceled"];break}
                if Self.conflictCancel {status=409;payload=["message":"Unrelated conflict"];break}
                payload=["id":"lsrq_mock","status":Self.rejectCancel ? "approved" : "canceled"]
            default:status=404;payload=["message":"Not found"]
            }
        }
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:payload))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@main struct Tests {
    @MainActor static func main() async throws {
        precondition(spendLimitValue(["limit":50000],"limit")=="USD 500.00")
        precondition(spendLimitValue(["remaining":0],"remaining")=="USD 0.00")
        precondition(spendLimitValue(["limit":NSNull()],"limit")=="无限额")
        precondition(spendLimitValue(nil,"limit")=="未返回")
        print("PASS: spend limits distinguish monetary values, zero, unlimited and missing fields")
        let report=ErrorReport(error:"Link HTTP 401: token SECRET user@example.com card 4242424242424242 cvc 123",version:"2.7.4")
        precondition(report.http_status==401 && report.category=="authorization")
        for value in ["SECRET","user@example.com","4242424242424242","cvc"] {precondition(!report.preview.contains(value))}
        let payload=try JSONSerialization.jsonObject(with:report.json) as! [String:Any]
        precondition(Set(payload.keys)==Set(["schema","app_version","os_version","category","http_status"]))
        let logDirectory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:logDirectory)}
        let log=ErrorLogStore(directory:logDirectory)
        for _ in 0..<205 {try log.append(report)}
        let logText=try String(contentsOf:log.fileURL,encoding:.utf8)
        precondition(logText.split(separator:"\n").count==200 && !logText.contains("SECRET"))
        let attributes=try FileManager.default.attributesOfItem(atPath:log.fileURL.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue==0o600)
        print("PASS: bounded private local logs, sensitive fields excluded")
        print("PASS: report payload contains only allowlisted fields, no raw error text or credentials")
        let templateSuite="link-card-templates-test-"+UUID().uuidString
        let templateDefaults=UserDefaults(suiteName:templateSuite)!
        defer {templateDefaults.removePersistentDomain(forName:templateSuite)}
        let templateModel=Model();templateModel.configureTemplates(account:"first",defaults:templateDefaults)
        var template=MerchantTemplate(name:"Meals",merchant:"Example",url:"https://example.com",amount:"1500",currency:"usd",item:"Meal",interval:"month",intervalCount:1)
        try templateModel.saveTemplate(template)
        let restoredTemplateModel=Model();restoredTemplateModel.configureTemplates(account:"first",defaults:templateDefaults)
        precondition(restoredTemplateModel.templates==[template])
        let otherTemplates=Model();otherTemplates.configureTemplates(account:"second",defaults:templateDefaults)
        precondition(otherTemplates.templates.isEmpty)
        template.amount="2000";try templateModel.saveTemplate(template)
        precondition(templateModel.templates.count==1 && templateModel.templates[0].amount=="2000")
        var invalidTemplate=template;invalidTemplate.url="not-a-url"
        do {try templateModel.saveTemplate(invalidTemplate);fatalError("Invalid template accepted")} catch {}
        precondition(templateModel.templates[0].url=="https://example.com")
        let encodedTemplate=String(data:try JSONEncoder().encode(template),encoding:.utf8)!
        precondition(!encodedTemplate.contains("payment_details") && !encodedTemplate.contains("cvc"))
        templateModel.deleteTemplate(template.id)
        restoredTemplateModel.configureTemplates(account:"first",defaults:templateDefaults)
        precondition(restoredTemplateModel.templates.isEmpty)
        print("PASS: templates persist per account, update in place, validate before saving, delete and exclude credentials")
        var tracker=RequestEventTracker()
        let pending=RequestItem(raw:["id":"lsrq_events","status":"pending_approval"])
        let approved=RequestItem(raw:["id":"lsrq_events","status":"approved"])
        let paid=RequestItem(raw:["id":"lsrq_events","status":"approved","payment_history":[["link_transaction_id":"txn_1","outcome":"success"]],"payment_status_details":["link_transaction_id":"txn_1","outcome":"success"]])
        precondition(tracker.observe(pending).isEmpty)
        precondition(tracker.observe(approved)==[.approved])
        precondition(tracker.observe(approved).isEmpty)
        precondition(tracker.observe(paid)==[.paymentSucceeded])
        precondition(tracker.observe(paid).isEmpty)
        var historical=RequestEventTracker();precondition(historical.observe(paid).isEmpty)
        let declined=RequestItem(raw:["id":"lsrq_events","status":"declined"])
        precondition(tracker.observe(declined)==[.failed])
        let failedPayment=RequestItem(raw:["id":"lsrq_events","status":"declined","payment_history":[["link_transaction_id":"txn_2","outcome":"failed"]]])
        precondition(tracker.observe(failedPayment)==[.paymentFailed])
        let notificationModel=Model();notificationModel.requests=[pending];notificationModel.checkingAccount=false
        var emitted:[RequestEvent]=[];notificationModel.emitNotification={event,_ in emitted.append(event)}
        notificationModel.setNotifications(true);notificationModel.observeEvents([approved,paid,paid])
        precondition(emitted==[.approved,.paymentSucceeded])
        notificationModel.setNotifications(false);notificationModel.observeEvents([declined])
        precondition(emitted==[.approved,.paymentSucceeded])
        notificationModel.requests=[pending,RequestItem(raw:["id":"lsrq_sub","status":"approved","recurring":["interval":"month"]]),RequestItem(raw:["id":"lsrq_invalid","status":"approved","recurring":["interval":"hour"]])]
        precondition(notificationModel.subscriptionRequests.map(\.id)==["lsrq_sub"])
        print("PASS: subscription filtering, silent history baseline, status/payment transitions, deduplication and notification opt-out")
        let fillCard=try AutofillCard(details:[("Card number","4242 4242 4242 4242"),("CVC","123"),("Expiration","3/30")],billing:["line1":"123 Mock Street","postal":"98000"])
        precondition(fillCard.values["number"]=="4242424242424242" && fillCard.values["month"]=="03" && fillCard.values["year"]=="2030")
        precondition(fillCard.values["line1"]=="123 Mock Street" && fillCard.values["name"]==nil)
        do {_ = try AutofillCard(details:[("Card number","4242424242424242"),("CVC",""),("Expiration","12/2030")],billing:[:]);fatalError("Missing CVC accepted")} catch {}
        do {_ = try AutofillCard(details:[("Card number","4242424242424242"),("CVC","123"),("Expiration","13/2030")],billing:[:]);fatalError("Invalid month accepted")} catch {}
        let billingModel=Model();billingModel.detail=[("Card number","MOCK")];billingModel.billingFields=["line1":"Mock"]
        billingModel.detail=[];precondition(billingModel.billingFields.isEmpty)
        precondition(L10n.text("填入 Safari…",language:.english)=="Fill in Safari…")
        print("PASS: autofill validates card fields, normalizes expiry, preserves only supplied billing fields and clears billing with credentials")
        let alertLimits:[String:Any]=["per_transaction":["limit":50000],"daily":["limit":100000,"remaining":15000],"thirty_day":["limit":200000,"remaining":0]]
        let limitAlerts=SpendLimitAlert.evaluate(alertLimits)
        precondition(limitAlerts.map(\.scope)==["daily","thirty_day"] && limitAlerts.map(\.level)==["near","exhausted"])
        let draftAlerts=SpendLimitAlert.evaluate(alertLimits,amount:60000)
        precondition(draftAlerts.count==3 && draftAlerts.allSatisfy{$0.level=="insufficient"})
        precondition(!SpendLimitAlert.evaluate(alertLimits,amount:60000,currency:"cad").contains{$0.level=="insufficient"})
        precondition(SpendLimitAlert.evaluate(["daily":["limit":100,"remaining":20]]).isEmpty)
        precondition(SpendLimitAlert.evaluate(["daily":["limit":100,"used":99]]).isEmpty)
        precondition(SpendLimitAlert.evaluate(["daily":["limit":NSNull(),"remaining":0]]).isEmpty)
        precondition(SpendLimitAlert.evaluate(["daily":["limit":true,"remaining":0]]).isEmpty)
        precondition(SpendLimitAlert.evaluate(["daily":["limit":100,"remaining":Double.nan]]).isEmpty)
        precondition(SpendLimitAlert.evaluate(["per_transaction":["limit":0]]).first?.level=="exhausted")
        precondition(SpendLimitAlert.evaluate(["per_transaction":["limit":50000]],amount:50000).isEmpty)
        let filteredOne=RequestItem(raw:["id":"lsrq_cafe","merchant_name":"Café Costco","merchant_url":"https://costco.com","context":"Shop card","status":"approved","payment_details":"csmrpd_first"])
        let filteredTwo=RequestItem(raw:["id":"lsrq_other","merchant_name":"Other","status":"pending_approval","payment_details":["id":"csmrpd_second"],"recurring":["interval":"month"]])
        var filters=RequestFilter(query:"cafe COSTCO",status:"approved",paymentID:"csmrpd_first",kind:"single")
        precondition(filters.matches(filteredOne) && !filters.matches(filteredTwo))
        filters.query="costco.com Shop";precondition(filters.matches(filteredOne))
        filters.paymentID="csmrpd_second";precondition(!filters.matches(filteredOne))
        filters=RequestFilter(kind:"recurring");precondition(!filters.matches(filteredOne) && filters.matches(filteredTwo))
        precondition(RequestFilter.fundingID(filteredTwo)=="csmrpd_second")
        precondition(RequestFilter.fundingID(RequestItem(raw:["payment_method":"pm_fallback"]))=="pm_fallback")
        precondition(!RequestFilter(query:"  ").isActive && RequestFilter().matches(filteredOne))
        precondition(RequestFilter(status:"unknown_new_state").matches(RequestItem(raw:["status":"unknown_new_state"])))
        print("PASS: limit thresholds, explicit zero/unlimited/missing data, no FX conversion, and compound local merchant/status/funding-card/type filters")
        let nicknameCard:[String:Any] = ["brand":"amex","last4":"1000"]
        precondition(paymentMethodLabel(["nickname":" Gold ","card_details":nicknameCard]) == "Gold · amex …1000")
        precondition(paymentMethodLabel(["nickname":NSNull(),"card_details":nicknameCard]) == "amex …1000")
        precondition(paymentMethodLabel(["nickname":"  ","card_details":nicknameCard]) == "amex …1000")
        precondition(paymentMethodLabel(["name":"Business Gold Card","card_details":nicknameCard]) == "Business Gold Card · amex …1000")
        precondition(paymentMethodLabel(["nickname":"Custom","name":"Business Gold Card","card_details":nicknameCard]) == "Custom · amex …1000")
        print("PASS: payment method nicknames, whitespace trimming, and missing nickname fallback")
        let generated=Model.purchaseContext(merchant:"Example Store",url:"https://example.com",amount:"200",currency:"jpy",item:"Lunch")
        precondition(generated.count>=100 && generated.contains("200 minor units in JPY") && generated.contains("Lunch") && generated.contains("Example Store"))
        precondition(RequestItem(raw:["status":"pending_approval","approval_url":"https://app.link.com/activity/approve/lsrq_mock"]).approvalLink != nil)
        precondition(RequestItem(raw:["status":"approved","approval_url":"https://app.link.com/activity/approve/lsrq_mock"]).approvalLink == nil)
        precondition(RequestItem(raw:["status":"pending_approval","approval_url":"https://example.com"]).approvalLink == nil)
        print("PASS: generated purchase context, pending approval filtering, and trusted approval links")
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[MockProtocol.self]
        let api=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_OLD",refresh_token:"MOCK_REFRESH",expires_at:Date().timeIntervalSince1970*1000+600000),persistTokens:false)
        let bridgeModel=Model(api:api);bridgeModel.isSignedIn=true;bridgeModel.checkingAccount=false
        let bridgeAccounts=AccountManager(initialModel:bridgeModel)
        let bridge=MCPBridge();bridge.configure(bridgeAccounts)
        let callsBeforeInvalid=MockProtocol.calls.count
        let invalidCreate=await bridge.handle(["name":"link_card_create_request","arguments":["account_id":"link","confirmed":false]])
        precondition(invalidCreate["isError"] as? Bool==true && MockProtocol.calls.count==callsBeforeInvalid)
        let invalidAccount=await bridge.handle(["name":"link_card_get_request","arguments":["account_id":UUID().uuidString,"request_id":"lsrq_mock"]])
        precondition(invalidAccount["isError"] as? Bool==true && MockProtocol.calls.count==callsBeforeInvalid)
        bridgeModel.awaitingAccountAdmission=true
        let notAdmitted=await bridge.handle(["name":"link_card_requests","arguments":["account_id":"link"]])
        precondition(notAdmitted["isError"] as? Bool==true && MockProtocol.calls.count==callsBeforeInvalid)
        bridgeModel.awaitingAccountAdmission=false
        let mcpRead=await bridge.handle(["name":"link_card_get_request","arguments":["account_id":"link","request_id":"lsrq_mock"]])
        precondition(mcpRead["isError"] as? Bool==false && !MockProtocol.calls.last!.url!.absoluteString.contains("include=card"))
        let serializedMCP=String(data:try JSONSerialization.data(withJSONObject:mcpRead),encoding:.utf8)!
        precondition(!serializedMCP.contains("MOCK_NUMBER") && !serializedMCP.contains("MOCK_CVC"))
        let diagnostics=MCPBridge.failureDiagnostics(["error":["code":"blocked","message":"Cannot issue card","card":["number":"SECRET_PAN"],"access_token":"SECRET_TOKEN"],"failure_reason":"billing details","status_details":["failed":["next_action":["display_message":"Verify identity","action_url":"SECRET_URL"]]]])
        let diagnosticJSON=String(decoding:try JSONSerialization.data(withJSONObject:diagnostics),as:UTF8.self)
        assert(diagnosticJSON.contains("blocked") && diagnosticJSON.contains("billing details") && diagnosticJSON.contains("Verify identity") && !diagnosticJSON.contains("SECRET"))
        let redacted=MCPBridge.metadata(["id":"lsrq_mock","status":"pending_approval","card":["number":"SECRET_PAN","cvc":"SECRET_CVC"],"access_token":"SECRET_TOKEN","_next":["command":"evil"],"approval_url":"https://evil.example/approve","payment_history":[["outcome":"success","secret":"SECRET_HISTORY"]]])
        let safeText=String(data:try JSONSerialization.data(withJSONObject:redacted),encoding:.utf8)!
        precondition(!safeText.contains("SECRET") && redacted["approval_url"]==nil && redacted["_next"]==nil)
        let createArgs:[String:Any]=["account_id":"link","confirmed":true,"payment_method_id":"csmrpd_mock","merchant_name":"Mock merchant","merchant_url":"https://example.com","item":"Mock item","amount":1500,"currency":"usd","idempotency_key":UUID().uuidString,"interval":"month"]
        let mcpCreated=await bridge.handle(["name":"link_card_create_request","arguments":createArgs])
        precondition(mcpCreated["isError"] as? Bool==false && MockProtocol.lastCreateBody["request_approval"] as? Bool==true)
        precondition(MockProtocol.lastCreateBody["approve"]==nil && MockProtocol.lastCreateBody["expires_at"]==nil)
        precondition(MockProtocol.lastCreateBody["idempotency_key"] as? String==createArgs["idempotency_key"] as? String)
        precondition(bridgeModel.requests.first?.id=="lsrq_mock")
        bridgeModel.approvalWatch?.cancel()
        var deniedCreate=createArgs;deniedCreate["confirmed"]=false
        let beforeDenied=MockProtocol.calls.count
        let deniedMCP=await bridge.handle(["name":"link_card_create_request","arguments":deniedCreate])
        precondition(deniedMCP["isError"] as? Bool==true && MockProtocol.calls.count==beforeDenied)
        MockProtocol.requestStatus="created"
        let approvalReply=await bridge.handle(["name":"link_card_request_approval","arguments":["account_id":"link","request_id":"lsrq_mock","confirmed":true]])
        precondition(approvalReply["isError"] as? Bool==false && bridgeModel.pendingID=="lsrq_mock")
        precondition((approvalReply["structuredContent"] as? [String:Any])?["approval_url"] as? String=="https://app.link.com/activity/approve/lsrq_mock")
        bridgeModel.approvalWatch?.cancel();MockProtocol.requestStatus="approved"
        bridgeModel.detail=[("Spend request ID","lsrq_mock"),("Card number","MOCK")]
        let canceledMCP=await bridge.handle(["name":"link_card_cancel_request","arguments":["account_id":"link","request_id":"lsrq_mock","confirmed":true]])
        precondition(canceledMCP["isError"] as? Bool==false && bridgeModel.detail.isEmpty && !bridgeModel.requests.contains{$0.id=="lsrq_mock"})
        MockProtocol.terminalCancel=true;MockProtocol.requestStatus="approved"
        let terminalMCP=await bridge.handle(["name":"link_card_cancel_request","arguments":["account_id":"link","request_id":"lsrq_mock","confirmed":true]])
        precondition(terminalMCP["isError"] as? Bool==true)
        let terminalData=terminalMCP["structuredContent"] as! [String:Any]
        precondition((terminalData["request"] as? [String:Any])?["status"] as? String=="expired")
        MockProtocol.terminalCancel=false;MockProtocol.requestStatus="approved"
        var badAmount=createArgs;badAmount["amount"]=true
        do {try MCPTools.validate(name:"link_card_create_request",args:badAmount);fatalError("Boolean amount accepted")} catch {}
        var extraArg=createArgs;extraArg["approve"]=true
        do {try MCPTools.validate(name:"link_card_create_request",args:extraArg);fatalError("Delegated approval accepted")} catch {}
        let socketDir=URL(fileURLWithPath:"/tmp/lcmcp-"+String(UUID().uuidString.prefix(8)),isDirectory:true)
        let socketPath=socketDir.appendingPathComponent("mcp.sock").path
        let listener=try LocalMCPListener(path:socketPath) {_,complete in complete(MCPTools.result(["mock":true]))}
        let socketReply=try MCPWire.call(["mock_request":true],path:socketPath)
        precondition((socketReply["structuredContent"] as? [String:Any])?["mock"] as? Bool==true)
        let socketAttributes=try FileManager.default.attributesOfItem(atPath:socketPath)
        precondition((socketAttributes[.posixPermissions] as? NSNumber)?.intValue==0o600)
        listener.stop();try? FileManager.default.removeItem(at:socketDir)
        let unsafeDir=URL(fileURLWithPath:"/tmp/lcmcp-"+String(UUID().uuidString.prefix(8)),isDirectory:true)
        try FileManager.default.createDirectory(at:unsafeDir,withIntermediateDirectories:true)
        let regular=unsafeDir.appendingPathComponent("mcp.sock");try Data("keep".utf8).write(to:regular)
        do {_ = try LocalMCPListener(path:regular.path) {_,done in done([:])};fatalError("Replaced non-socket file")} catch {}
        let unchanged=try String(contentsOf:regular);precondition(unchanged=="keep");try FileManager.default.removeItem(at:unsafeDir)
        print("PASS: MCP schema/admission/account gates, safe metadata, no PAN fetch, confirmed idempotent create, and private same-user socket transport")
        let accountA=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_ACCOUNT_A",refresh_token:nil,expires_at:Date().timeIntervalSince1970*1000+600000),persistTokens:false,storageAccount:"test-A")
        let accountB=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_ACCOUNT_B",refresh_token:nil,expires_at:Date().timeIntervalSince1970*1000+600000),persistTokens:false,storageAccount:"test-B")
        _ = try await accountA.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_ACCOUNT_A")
        _ = try await accountB.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_ACCOUNT_B")
        try await accountA.logout()
        let stillSignedIn=await accountB.hasSession();precondition(stillSignedIn)
        _ = try await accountB.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_ACCOUNT_B")
        precondition((TokenStore.query("A")[kSecAttrAccount as String] as? String)=="A")
        precondition((TokenStore.query("B")[kSecAttrAccount as String] as? String)=="B")
        print("PASS: simultaneous account sessions use isolated tokens and Keychain keys; logout leaves the other session intact")
        precondition(sameLinkAccount(id:"usr_1",email:"a@example.com",otherID:"usr_1",otherEmail:"changed@example.com"))
        precondition(sameLinkAccount(id:"",email:" A@EXAMPLE.COM ",otherID:"usr_1",otherEmail:"a@example.com"))
        precondition(!sameLinkAccount(id:"usr_1",email:"a@example.com",otherID:"usr_2",otherEmail:"a@example.com"))
        precondition(!sameLinkAccount(id:"",email:"",otherID:"",otherEmail:""))
        let original=Model(api:api);original.checkingAccount=false;original.isSignedIn=true
        original.account=SignedInAccount(["id":"user_mock","email":"example@example.com"])
        let manager=AccountManager(initialModel:original,makeModel:{slot in
            Model(api:NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_CANDIDATE",refresh_token:nil,expires_at:Date().timeIntervalSince1970*1000+600000),persistTokens:false,storageAccount:slot))
        })
        manager.add(startLogin:false)
        let duplicate=manager.activeModel
        let beforeAdmission=MockProtocol.calls.count
        duplicate.loadMethods()
        precondition(MockProtocol.calls.count==beforeAdmission)
        await duplicate.refreshAccount()
        precondition(manager.records.count==2 && manager.activeModel===duplicate)
        precondition(manager.accountGroups.count==1 && manager.activeGroup?.sessions.count==2)
        let duplicateSession=await duplicate.api.hasSession();precondition(duplicateSession)
        let originalSession=await original.api.hasSession();precondition(originalSession)
        manager.add(startLogin:false)
        let distinct=manager.activeModel
        MockProtocol.profileID="user_distinct";MockProtocol.profileEmail="other@example.com"
        await distinct.refreshAccount()
        precondition(manager.records.count==3 && manager.accountGroups.count==2 && manager.activeModel===distinct && distinct.isSignedIn && !distinct.awaitingAccountAdmission)
        MockProtocol.profileID="user_mock";MockProtocol.profileEmail="example@example.com"
        manager.selectGroup("link")
        precondition(manager.activeModel===duplicate)
        manager.select("link")
        precondition(manager.activeModel===original)
        let restoredGroups = AccountGroup.group([
            AccountRecord(id: "first", label: " A@example.com "),
            AccountRecord(id: "second", label: "a@example.com"),
            AccountRecord(id: "third", label: "b@example.com"),
            AccountRecord(id: "unverified", label: "")
        ])
        precondition(restoredGroups.map { $0.sessions.map(\.id) } == [["first", "second"], ["third"], ["unverified"]])
        print("PASS: duplicate account emails group across saved and new sessions; both sessions remain selectable")
        precondition(VerificationInfo(["agent_wallet_step_up":["status":"identity_verification","action_url":"https://app.link.com/finish_setup"]]).actionURL != nil)
        precondition(VerificationInfo(["agent_wallet_step_up":["status":"pending","action_url":"https://app.link.com.evil.example/verify"]]).actionURL == nil)
        let tools=Model(api:api)
        tools.transactionStart="2026-10-01";tools.transactionEnd="2026-10-24";tools.transactionOrigin="link"
        tools.loadTransactions();try await idle(tools)
        precondition(tools.transactions.count==1 && tools.transactionsHaveMore)
        let query=URLComponents(url:MockProtocol.calls.last!.url!,resolvingAgainstBaseURL:false)!.queryItems!
        precondition(query.contains{$0.name=="date_start" && $0.value=="2026-10-01"})
        tools.loadTransactions(more:true);try await idle(tools)
        precondition(tools.transactions.count==2 && !tools.transactionsHaveMore)
        tools.transactionStart="bad-date"
        let beforeInvalidDate=MockProtocol.calls.count
        tools.loadTransactions();try await idle(tools)
        precondition(MockProtocol.calls.count==beforeInvalidDate)
        tools.transactionStart="2026-10-01";MockProtocol.transactionForbidden=true
        tools.loadTransactions();try await idle(tools)
        precondition(tools.transactionsNeedAuthorization && tools.lastError.contains("403"))
        MockProtocol.transactionForbidden=false
        tools.methods=[["id":"csmrpd_mock"],["id":"csmrpd_other","is_default":true]]
        tools.updateMethod("csmrpd_mock",nickname:" Work ",isDefault:true);try await idle(tools)
        precondition(MockProtocol.methodBody["nickname"] as? String=="Work" && tools.methods[0]["nickname"] as? String=="Work")
        precondition(tools.methods[1]["is_default"] as? Bool==false)
        MockProtocol.rejectMethodUpdate=true
        tools.updateMethod("csmrpd_mock",nickname:"Should not persist",isDefault:false);try await idle(tools)
        precondition(tools.methods[0]["nickname"] as? String=="Work")
        MockProtocol.rejectMethodUpdate=false
        let usd=WalletTransaction(raw:["amount":-1500,"currency":"usd"])
        precondition(usd.formattedAmount.contains("15.00"))
        let yen=WalletTransaction(raw:["amount":100,"currency":"jpy"])
        precondition(yen.formattedAmount.contains("100") && !yen.formattedAmount.contains("1.00"))
        print("PASS: filtered transaction pagination, dates, permission errors, payment updates and verification URL validation")
        let upgradeAPI=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_UPGRADE_OLD",refresh_token:nil,expires_at:Date().timeIntervalSince1970*1000+600000,scope:"payment_methods.agentic,userinfo:read, extra:read\tuserinfo:read",authorization_details:[AuthorizationGrant(type:"source",actions:["read_balances"])]),persistTokens:false)
        let upgradeFlow=try await upgradeAPI.beginLogin(upgradeFor:SignedInAccount(["id":"user_mock","email":"example@example.com"]))
        precondition(upgradeFlow.requestedScope=="extra:read payment_methods.agentic userinfo:read")
        precondition(MockProtocol.lastDeviceScope=="extra:read payment_methods.agentic userinfo:read")
        precondition(Set(upgradeFlow.requestedGrants!.flatMap(\.actions))==Set(["read_balances","read_link_transactions","read_external_transactions"]))
        _ = try await upgradeAPI.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_UPGRADE_OLD")
        MockProtocol.profileID="different_account"
        do {_ = try await upgradeAPI.finishLogin(upgradeFlow);fatalError("Wrong-account upgrade accepted")} catch {}
        _ = try await upgradeAPI.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_UPGRADE_OLD")
        MockProtocol.profileID="user_mock"
        let upgraded=try await upgradeAPI.finishLogin(upgradeFlow);precondition(upgraded)
        _ = try await upgradeAPI.methods()
        precondition(MockProtocol.calls.last!.value(forHTTPHeaderField:"Authorization")=="Bearer MOCK_NEW")
        print("PASS: explicit authorization upgrade preserves scopes and old session until verified; wrong-account grants rejected")
        let list=try await api.list(history:true)
        precondition(objects(list).contains{str($0,"id")=="lsrq_mock"})
        precondition(MockProtocol.calls.last!.url!.query=="include_history=true")
        _ = try await api.methods()
        let card=try await api.retrieve("lsrq_mock",card:true)
        precondition(find(card,["cvc"])=="MOCK_CVC")
        precondition(MockProtocol.calls.last!.url!.query=="include=card")
        _ = try await api.create(["payment_details":"csmrpd_mock","amount":1500,"request_approval":true,"idempotency_key":"mock_unique"])
        precondition(MockProtocol.calls.last!.httpMethod=="POST")
        _ = try await api.cancel("lsrq_mock")
        precondition(MockProtocol.calls.last!.url!.path.hasSuffix("/cancel"))
        let count=MockProtocol.calls.count
        do {_ = try await api.retrieve("lsrq_bad/other");fatalError("Invalid ID accepted")} catch {}
        precondition(MockProtocol.calls.count==count)
        MockProtocol.force401=true
        _ = try await api.methods()
        precondition(MockProtocol.calls.contains{$0.url!.path=="/device/token"})
        let login=try await api.beginLogin()
        precondition(login.requestedScope=="userinfo:read payment_methods.agentic")
        precondition(MockProtocol.lastDeviceScope=="userinfo:read payment_methods.agentic")
        print("PASS: normal and upgrade login send separate space-delimited scopes; comma/whitespace scopes normalized and deduplicated")
        precondition(login.phrase=="MOCK PHRASE")
        let loggedIn=try await api.finishLogin(login);precondition(loggedIn)
        let model=Model(api:api)
        precondition(model.loadingMessage=="正在检查登录并加载账户…")
        await model.refreshAccount()
        precondition(model.loadingMessage==nil)
        model.loggingIn=true;precondition(model.loadingMessage=="正在等待 Link 登录授权…")
        model.loggingIn=false;model.busy=true;precondition(model.loadingMessage=="正在加载或更新数据…")
        model.busy=false;precondition(model.loadingMessage==nil)
        print("PASS: loading state distinguishes account checks, login authorization and data operations; clears when idle")
        precondition(model.isSignedIn && !model.checkingAccount)
        precondition(model.account?.name=="Example User" && model.account?.email=="example@example.com")
        // A temporary network error must not turn an existing session into a logged-out UI.
        MockProtocol.profileUnavailable=true
        await model.refreshAccount()
        precondition(model.isSignedIn && model.account?.email=="example@example.com")
        MockProtocol.profileUnavailable=false
        let expiredAPI=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_OLD",refresh_token:nil,expires_at:Date().timeIntervalSince1970*1000+600000),persistTokens:false)
        let expiredModel=Model(api:expiredAPI)
        await expiredModel.refreshAccount()
        precondition(!expiredModel.isSignedIn && expiredModel.account==nil && !expiredModel.checkingAccount)
        MockProtocol.revokeRefresh=true
        let revokedAPI=NativeLink(session:URLSession(configuration:config),testTokens:LinkTokens(access_token:"MOCK_OLD",refresh_token:"MOCK_REFRESH",expires_at:0),persistTokens:false)
        let revokedModel=Model(api:revokedAPI)
        revokedModel.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        revokedModel.detail=[("CVC","MOCK_CVC")]
        await revokedModel.refreshAccount()
        precondition(!revokedModel.isSignedIn && revokedModel.account==nil && revokedModel.detail.isEmpty && revokedModel.requests.isEmpty)
        precondition(revokedModel.lastError.contains("revoked"))
        let hasRevokedSession=await revokedAPI.hasSession()
        precondition(!hasRevokedSession)
        MockProtocol.revokeRefresh=false
        revokedModel.openLoginPage={_ in false}
        revokedModel.login()
        while revokedModel.loginURL==nil {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(revokedModel.message=="无法自动打开浏览器，请点击下方登录链接完成授权。" && revokedModel.loginURL != nil)
        await revokedModel.loginTask?.value
        while revokedModel.busy {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(revokedModel.isSignedIn && revokedModel.account?.email=="example@example.com" && revokedModel.lastError.isEmpty)
        print("PASS: revoked refresh token restores login and fresh authorization recovers the session")
        // Successful device authorization loads the verified profile immediately.
        var openedLoginPages:[URL]=[]
        model.openLoginPage={url in openedLoginPages.append(url);return true}
        model.login()
        await model.loginTask?.value
        precondition(openedLoginPages.count==1 && openedLoginPages[0].absoluteString=="https://app.link.com/login")
        print("PASS: explicit login automatically opens its validated authorization page exactly once")
        while model.busy { try await Task.sleep(nanoseconds:10_000_000) }
        precondition(model.isSignedIn && model.account?.email=="example@example.com" && !model.loggingIn)
        func idle(_ model:Model) async throws {while model.busy {try await Task.sleep(nanoseconds:10_000_000)}}
        let logoutModel=Model(api:revokedAPI)
        await logoutModel.refreshAccount()
        logoutModel.detail=[("CVC","MOCK_CVC")];logoutModel.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        logoutModel.methods=[["id":"csmrpd_mock"]];logoutModel.pendingID="lsrq_mock";logoutModel.approvalURL="https://app.link.com/activity/approve/lsrq_mock"
        let beforeLogoutCalls=MockProtocol.calls.count
        logoutModel.logout();try await idle(logoutModel)
        precondition(!logoutModel.isSignedIn && logoutModel.account==nil && logoutModel.detail.isEmpty && logoutModel.requests.isEmpty && logoutModel.methods.isEmpty)
        precondition(logoutModel.pendingID.isEmpty && logoutModel.approvalURL.isEmpty && logoutModel.message=="已退出登录。")
        precondition(MockProtocol.calls.count==beforeLogoutCalls)
        let sessionAfterLogout=await revokedAPI.hasSession();precondition(!sessionAfterLogout)
        logoutModel.login();await logoutModel.loginTask?.value;try await idle(logoutModel)
        precondition(logoutModel.isSignedIn)
        print("PASS: logout clears local session and sensitive state without API mutations; fresh login works")
        let closedPanel=Model(api:api)
        closedPanel.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        closedPanel.show("lsrq_mock");closedPanel.displayCredentials=false
        try await idle(closedPanel)
        precondition(closedPanel.detail.isEmpty && closedPanel.requests[0].raw["card"]==nil)
        closedPanel.displayCredentials=true
        closedPanel.show("lsrq_mock");try await idle(closedPanel)
        precondition(closedPanel.detail.contains{$0.0=="CVC" && $0.1=="MOCK_CVC"})
        precondition(closedPanel.requests[0].raw["card"]==nil)
        print("PASS: closed panel discards in-flight credentials, metadata stays card-free, reopening permits explicit retrieval")
        let context=String(repeating:"Mock purchase details. ",count:8)
        model.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context)
        try await idle(model)
        precondition(MockProtocol.lastCreateBody["expires_at"]==nil)
        precondition(model.lastCreatedID=="lsrq_mock" && !model.detail.isEmpty)
        precondition(MockProtocol.lastCreateBody["recurring"]==nil)
        for interval in ["day","week","month","year"] {
            model.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context,recurringInterval:interval,recurringCount:2)
            try await idle(model)
            let recurring=MockProtocol.lastCreateBody["recurring"] as! [String:Any]
            precondition(str(recurring,"interval")==interval && recurring["interval_count"] as? Int==2)
            precondition(MockProtocol.lastCreateBody["request_approval"] as? Bool==true)
        }
        let callsBefore=MockProtocol.calls.count
        model.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context,recurringInterval:"month",recurringCount:0)
        try await idle(model)
        precondition(MockProtocol.calls.count==callsBefore && model.creationError != nil)
        precondition(RecurringSchedule.from(["recurring":["interval":"month"]])?.count==1)
        precondition(RecurringSchedule(interval:"hour",count:1)==nil)
        print("PASS: recurring day/week/month/year payloads require approval; one-time omits recurrence; invalid schedules make no request")
        model.history=true
        MockProtocol.rejectCancel=true
        model.cancel(model.requests[0]);try await idle(model)
        precondition(model.requests[0].status != "canceled" && !model.detail.isEmpty)
        MockProtocol.rejectCancel=false
        model.cancel(model.requests[0]);try await idle(model)
        precondition(model.requests[0].status=="canceled" && model.detail.isEmpty)
        model.show("lsrq_mock");try await idle(model)
        precondition(model.detail.isEmpty)
        let fresh=Model(api:api)
        fresh.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context)
        try await idle(fresh)
        precondition(MockProtocol.lastCreateBody["expires_at"]==nil)
        fresh.cancel(fresh.requests[0]);try await idle(fresh)
        precondition(fresh.requests.isEmpty && fresh.detail.isEmpty)
        precondition(!RequestItem(raw:["status":"expired"]).canCancel)
        precondition(!RequestItem(raw:["status":"approved","expires_at":1]).canCancel)
        let terminal=Model(api:api);terminal.history=true
        terminal.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        terminal.detail=[("Spend request ID","lsrq_mock"),("Card number","MOCK")]
        MockProtocol.terminalCancel=true
        terminal.cancel(terminal.requests[0]);try await idle(terminal)
        precondition(terminal.requests[0].status=="expired" && !terminal.requests[0].canCancel)
        precondition(terminal.detail.isEmpty && terminal.lastError.isEmpty && terminal.message.contains("已结束"))
        let cancelCount=MockProtocol.calls.filter{$0.url?.path.hasSuffix("/cancel")==true}.count
        terminal.cancel(terminal.requests[0]);try await idle(terminal)
        precondition(MockProtocol.calls.filter{$0.url?.path.hasSuffix("/cancel")==true}.count==cancelCount)
        let noHistory=Model(api:api);noHistory.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        noHistory.cancel(noHistory.requests[0]);try await idle(noHistory)
        precondition(noHistory.requests.isEmpty)
        let failedRefresh=Model(api:api);failedRefresh.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        MockProtocol.failTerminalRefresh=true
        failedRefresh.cancel(failedRefresh.requests[0]);try await idle(failedRefresh)
        precondition(!failedRefresh.requests[0].canCancel && failedRefresh.lastError.contains("刷新状态失败"))
        MockProtocol.failTerminalRefresh=false;MockProtocol.terminalCancel=false;MockProtocol.requestStatus="approved"
        let unrelated=Model(api:api);unrelated.requests=[RequestItem(raw:["id":"lsrq_mock","status":"approved"])]
        MockProtocol.conflictCancel=true
        unrelated.cancel(unrelated.requests[0]);try await idle(unrelated)
        precondition(unrelated.lastError.contains("Unrelated conflict") && unrelated.requests[0].canCancel)
        MockProtocol.conflictCancel=false
        print("PASS: terminal 409 refreshes status, disables repeat cancel, clears credentials; refresh failures and unrelated conflicts stay explicit")
        let rejected=Model(api:api)
        MockProtocol.rejectCreate=true
        rejected.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context)
        try await idle(rejected)
        precondition(rejected.lastCreatedID==nil && rejected.requests.isEmpty && rejected.approvalURL.isEmpty)
        precondition(rejected.creationError?.contains("Mock creation rejected")==true)
        precondition(rejected.lastError.contains("Mock creation rejected"))
        let savedError=rejected.lastError
        rejected.load();try await idle(rejected)
        precondition(rejected.lastError==savedError)
        rejected.lastError=""
        precondition(rejected.lastError.isEmpty)
        MockProtocol.rejectCreate=false
        print("PASS: error banner state persists across refresh and can be dismissed")
        print("PASS: failed creation exposes server error and never signals a successful request")
        let needsApproval=Model(api:api)
        MockProtocol.requestStatus="created"
        needsApproval.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context)
        try await idle(needsApproval)
        precondition(needsApproval.requests.first?.status=="pending_approval")
        precondition(needsApproval.approvalURL=="https://app.link.com/activity/approve/lsrq_mock")
        precondition(MockProtocol.calls.contains{$0.url?.path.hasSuffix("/request_approval")==true})
        needsApproval.approvalWatch?.cancel()
        needsApproval.requests=[RequestItem(raw:["id":"lsrq_mock","status":"created"])]
        needsApproval.requestApproval("lsrq_mock");try await idle(needsApproval)
        precondition(needsApproval.requests.first?.approvalLink != nil)
        needsApproval.approvalWatch?.cancel()
        print("PASS: created requests explicitly request approval; approval_link is normalized; existing requests can recover approval links")
        let delayed=Model(api:api)
        MockProtocol.emptyList=true;MockProtocol.requestStatus="pending_approval"
        delayed.create(payment:"csmrpd_mock",merchant:"Mock",url:"https://example.com",amount:"1500",currency:"usd",item:"Mock item",context:context)
        try await idle(delayed)
        precondition(delayed.requests.count==1 && delayed.requests[0].needsApproval && !delayed.approvalURL.isEmpty)
        precondition(delayed.message=="请求已创建，请在 Link 中批准。")
        delayed.approvalWatch?.cancel()
        delayed.load();try await idle(delayed)
        precondition(delayed.requests.count==1 && delayed.requests[0].needsApproval && delayed.requests[0].approvalLink != nil)
        precondition(!delayed.message.contains("没有活跃"))
        MockProtocol.requestStatus="approved"
        delayed.load();try await idle(delayed)
        precondition(delayed.requests.count==1 && delayed.requests[0].status=="approved")
        MockProtocol.requestStatus="expired"
        delayed.load();try await idle(delayed)
        precondition(delayed.requests.isEmpty)
        MockProtocol.emptyList=false;MockProtocol.requestStatus="approved"
        print("PASS: newly created requests survive list delay, preserve approval links, and reconcile terminal status")
        print("PASS: creation omits unsupported expires_at, server-confirmed cancellation, credential cleanup, and active/history list behavior")
        let fallback=SignedInAccount(["first_name":"Example","last_name":"User"])
        precondition(fallback.name=="Example User" && fallback.email.isEmpty)
        precondition(L10n.text("已登录",language:.english)=="Logged in")
        print("PASS: verified account profile, offline session retention, expired login recovery, and post-login account loading")
        // Existing messages must re-render when the language changes, preserving request IDs.
        precondition(L10n.text("请求 / 历史",language:.english)=="Requests / History")
        precondition(L10n.text("Card number",language:.chinese)=="卡号")
        precondition(L10n.status("pending_approval",language:.english)=="Pending approval")
        precondition(L10n.status("pending_approval",language:.chinese)=="等待批准")
        let notice="已取消请求 lsrq_mock。"
        precondition(L10n.text(notice,language:.english)=="Canceled request lsrq_mock.")
        precondition(L10n.text(notice,language:.chinese)==notice)
        precondition(L10n.text("自动刷新停止：现有登录已过期。请点击「登录 Link」建立独立 App 登录。",language:.english).contains("Your existing login expired"))
        precondition(L10n.text("无法读取 Keychain 登录凭证（-1）",language:.english)=="Unable to read Keychain credentials (-1)")
        precondition(L10n.text("merchant supplied context",language:.english)=="merchant supplied context")
        print("PASS: English/Chinese controls, card labels, statuses, dynamic messages, and error localization")
        print("PASS: native list/history, methods, card retrieval, create/cancel routing, ID validation, 401 refresh, device login; no CLI and no real writes")
    }
}
