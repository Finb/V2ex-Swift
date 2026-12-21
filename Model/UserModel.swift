//
//  UserModel.swift
//  V2ex-Swift
//
//  Created by huangfeng on 1/23/16.
//  Copyright © 2016 Fin. All rights reserved.
//

import UIKit
import Alamofire
import Ji
import ObjectMapper

class UserModel: BaseJsonModel {
    var status:String?
    var id:String?
    var url:String?
    var username:String?
    var website:String?
    var twitter:String?
    var psn:String?
    var btc:String?
    var location:String?
    var tagline:String?
    var bio:String?
    var avatar_mini:String?
    var avatar_normal:String?
    var avatar_large:String?
    var created:String?

    fileprivate static var dailyRedeemInProgress = false
    
    override func mapping(map: Map) {
        status <- map["status"]
        id <- map["id"]
        url <- map["url"]
        username <- map["username"]
        website <- map["website"]
        twitter <- map["twitter"]
        psn <- map["psn"]
        btc <- map["btc"]
        location <- map["location"]
        tagline <- map["tagline"]
        bio <- map["bio"]
        avatar_mini <- map["avatar_mini"]
        avatar_normal <- map["avatar_normal"]
        avatar_large <- map["avatar_large"]
        created <- map["created"]
    }
}

//MARK: - Request
extension UserModel{
    /**
     登录
     
     - parameter username:          用户名
     - parameter password:          密码
     - parameter once:              once
     - parameter completionHandler: 登录回调
     */
    class func Login(_ username:String,password:String ,once:String,
                     usernameFieldName:String ,passwordFieldName:String,
                     codeFieldName:String, code:String,
                     signinURL: URL, next: String = "/",
                     completionHandler: @escaping (V2ValueResponse<String>, Bool) -> Void){
        let prames: [String: Any] = [
            "once":once,
            "next":next,
            passwordFieldName:password,
            usernameFieldName:username,
            codeFieldName: code
        ]
        
        var postComponents = URLComponents(url: signinURL, resolvingAgainstBaseURL: false)
        postComponents?.queryItems = nil
        postComponents?.fragment = nil
        let postURL = postComponents?.url ?? signinURL
        
        var dict = MOBILE_CLIENT_HEADERS
        dict["Referer"] = signinURL.absoluteString
        //登录
        AF.request(postURL,method:.post, parameters: prames, headers: HTTPHeaders(dict)).responseJiHtml{
            (response) -> Void in
            let finalURL = response.response?.url
            let is2FA = finalURL?.path.contains("2fa") == true
            if let jiHtml = response.value{
                //判断有没有用户头像，如果有，则证明登录成功了
                let avatarImg = jiHtml.xPath("//*[@class='avatar mobile']")?.first ?? jiHtml.xPath("//*[@id='Rightbar']//img[contains(@class,'avatar')]")?.first
                if let avatarImg = avatarImg, let altUsername = avatarImg.attributes["alt"]{
                    completionHandler(V2ValueResponse(value: altUsername, success: true),is2FA)
                    return;
                }
                if let errMessage = jiHtml.xPath("//*[contains(@class, 'problem')]/ul/li")?.first?.value , errMessage.count > 0 {
                    completionHandler(V2ValueResponse(success: false,message: errMessage),false)
                    return
                }
                
                //edge 登录成功进入 2FA 页时可能没有头像节点
                if is2FA {
                    completionHandler(V2ValueResponse(value: username, success: true),true)
                    return
                }
            }
            else if is2FA {
                completionHandler(V2ValueResponse(value: username, success: true),true)
                return
            }
            completionHandler(V2ValueResponse(success: false,message: "登录失败"),false)
        }
    }
    
    class func twoFALogin(code:String,
                          completionHandler: @escaping (Bool) -> Void) {
        V2User.sharedInstance.getOnce { (response) in
            guard response.success, let once = V2User.sharedInstance.once else {
                completionHandler(false)
                return
            }
            let prames = [
                "code":code,
                "once":once
                ] as [String:Any]
            let url = V2EXURL + "2fa"
            AF.request(url, method: .post, parameters: prames, headers: HTTPHeaders(MOBILE_CLIENT_HEADERS)).responseJiHtml { (response) -> Void in
                if response.error == nil {
                    if let url = response.response?.url?.absoluteString, url.contains("2fa") {
                        completionHandler(false);
                    }
                    else{
                        completionHandler(true);
                    }
                }
                else{
                    completionHandler(false);
                }
            }
        }
    }
    
    class func getUserInfoByUsername(_ username:String ,completionHandler:((V2ValueResponse<UserModel>) -> Void)? ){
        
        _ = UserApi.provider.requestAPI(.getUserInfo(username: username))
            .mapResponseToObj(UserModel.self)
            .subscribe(onNext: { (userModel) in
                V2User.sharedInstance.user = userModel
                //将头像更新进 keychain保存的users中
                if let avatar = userModel.avatar_large?.avatarString {
                    V2UsersKeychain.sharedInstance.update(username, password: nil, avatar: avatar )
                }
                completionHandler?(V2ValueResponse(value: userModel, success: true))
                return ;
            }, onError: { (error) in
                completionHandler?(V2ValueResponse(success: false,message: "获取用户信息失败"))
            });
    }
    
    
    class func dailyRedeem() {
        dispatch_sync_safely_main_queue {
            guard V2User.sharedInstance.isLogin, !dailyRedeemInProgress else {
                return
            }
            dailyRedeemInProgress = true
            requestDailyMission()
        }
    }

    private class func requestDailyMission() {
        AF.request(V2EXURL + "mission/daily", headers: HTTPHeaders(MOBILE_CLIENT_HEADERS))
            .responseJiHtml { (response) in
                guard let jiHtml = response.value else {
                    print("获取每日任务页面失败")
                    dailyRedeemInProgress = false
                    return
                }

                if isDailyRewardRedeemed(jiHtml) {
                    dailyRedeemInProgress = false
                    return
                }

                guard let once = extractDailyRedeemOnce(jiHtml: jiHtml, data: response.data) else {
                    print("未找到每日登录奖励领取入口")
                    dailyRedeemInProgress = false
                    return
                }

                redeemDailyReward(once: once)
            }
    }

    private class func isDailyRewardRedeemed(_ jiHtml: Ji) -> Bool {
        if jiHtml.xPath("//*[contains(@class,'fa-ok-sign')]")?.first != nil {
            return true
        }
        if let data = jiHtml.data, let html = String(data: data, encoding: .utf8) {
            return html.contains("每日登录奖励已领取")
        }
        return false
    }

    private class func extractDailyRedeemOnce(jiHtml: Ji, data: Data?) -> String? {
        var candidates: [String] = []
        if let onclick = jiHtml.xPath("//input[starts-with(@value,'领取')]")?.first?["onclick"] {
            candidates.append(onclick)
        }
        if let data = data, let html = String(data: data, encoding: .utf8) {
            candidates.append(html)
        }

        guard let regex = try? NSRegularExpression(pattern: "/mission/daily/redeem\\?once=(\\d+)") else {
            return nil
        }
        for candidate in candidates {
            let nsString = candidate as NSString
            if let match = regex.firstMatch(in: candidate, options: [], range: NSRange(location: 0, length: nsString.length)),
               match.numberOfRanges > 1 {
                return nsString.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    private class func redeemDailyReward(once: String) {
        var headers = MOBILE_CLIENT_HEADERS
        headers["Referer"] = V2EXURL + "mission/daily"
        AF.request(V2EXURL + "mission/daily/redeem?once=" + once, headers: HTTPHeaders(headers))
            .responseString(encoding: nil) { (_) in
                AF.request(V2EXURL + "mission/daily", headers: HTTPHeaders(MOBILE_CLIENT_HEADERS))
                    .responseJiHtml { (response) in
                        if let jiHtml = response.value, isDailyRewardRedeemed(jiHtml) {
                            print("每日登录奖励 领取成功")
                            dispatch_sync_safely_main_queue {
                                V2Inform("已成功领取每日登录奖励")
                            }
                        }
                        else {
                            print("每日登录奖励 领取结果确认失败")
                        }
                        dailyRedeemInProgress = false
                    }
            }
    }
    
}
