const step = (title, text, screen, rows, active=0) => ({title,text,screen,rows,active});
export const topics = [
 {id:'people', icon:'🔍', name:'Find people', intro:'Start a conversation using a username, full phone number or an eligible saved contact. Contact matching is optional and privacy-controlled.', steps:[
  step('Open New chat','Choose Chats and tap New chat. Use this screen to look for someone before you send a message.','Chats',['Your conversations','New chat','Chat downloads'],1),
  step('Search by username or exact number','Enter the person’s username, or type their full number with the country code, such as +232 for Sierra Leone. Phone matching works only if they turned on phone discovery and their message settings allow it.','New chat',['Username or full phone number','Find saved phone contacts','Find your people']),
  step('Find saved contacts and start a chat','On Android or iOS, tap Find saved phone contacts and confirm the privacy notice before granting read-only contact access. Echo sends normalized phone numbers for a one-time match; it does not store your address book or contact names. Only eligible people appear, and you can open a chat from the results.','Saved contacts',['Confirm one-time matching','Eligible Echo accounts','Start a chat'],2)
 ]},
 {id:'privacy', icon:'🔒', name:'Privacy', intro:'Choose who can see your profile, contact you, or find you by number.', steps:[
  step('Open Privacy','Go to You and tap Privacy. Each control covers a different kind of visibility or contact.','You',['Edit profile','Privacy','Signed-in devices'],1),
  step('Choose an audience or access rule','Under Profile details, Online status, Messages or Calls, choose Nobody, My contacts or Everyone. Those choices apply to the control you are editing.','Privacy',['Profile details      My contacts','Online status          Nobody','Messages            My contacts']),
  step('Manage number discovery and followers','Find me by phone number is off by default. Turn it on only if you want people who saved your linked number to find you; whether they can message you still follows your message settings. Allow new followers controls new followers. Blocked people lists accounts you can unblock.','Privacy',['Find me by phone number','Allow new followers','Blocked people'])
 ]},
 {id:'account', icon:'👤', name:'Account & profile', intro:'Set up your account and keep control of your sign-in details and sessions.', steps:[
  step('Create an account','On the sign-in screen, choose Create account, then use email or a phone number with country code and a password. Follow the password indicators as you type. Verification options depend on availability.','Welcome to Echo',['Sign in','Create account','Email or phone'],1),
  step('Edit your profile','Choose a display name and username during setup, or skip and set them later under You → Edit profile. Your username helps others find the right account.','You',['Your profile','Edit profile','Privacy'],1),
  step('Manage your account and sessions','Open Account and data to link an email or phone, manage data, or request deletion. Signed-in devices lists sessions you can revoke. Sign out when using someone else’s device.','You',['Account and data','Signed-in devices','Sign out'])
 ]},
 {id:'chats', icon:'💬', name:'Chat & voice notes', intro:'Send messages, voice notes and attachments, then find permitted downloads again.', steps:[
  step('Open a chat','Open Chats and select a conversation. Write a message, use the emoji control or open attachments to choose an available file or photo.','Chat with Aminata',['Hello! 👋','Add attachment','Write a message'],2),
  step('Record a voice note','Tap the microphone control and allow access on a supported device. Review or cancel the clip, then send when you are ready. Long-press a message for actions such as reply or forward when available.','Voice note',['Allow microphone when prompted','Record or stop','Preview · Cancel · Send'],2),
  step('Find downloaded media','Open You → Chat downloads to see chat media saved privately to your phone. If a file has not downloaded yet, reconnect before opening it. Only forward content you have permission to share.','You',['Privacy','Chat downloads','Contacts'],1)
 ]},
 {id:'echoes', icon:'✍🏽', name:'Echoes & ReEchoes', intro:'Create your own Echo or redistribute an eligible original as a ReEcho.', steps:[
  step('Create an Echo','Open Community and tap Create. Add writing, photos or videos. Tap a video to edit it when offered, and check the audience before publishing.','Create an Echo',['What’s on your mind? Let it Echo.','Photo · Video · Record video','Echo Visibility'],2),
  step('Pick who can see and share it','Set the audience. Use the separate download and text/card options to control eligible viewers’ exports. Save draft where supported to keep working on this device.','Echo settings',['Echo Visibility','Allow picture downloads','Allow text and card sharing'],2),
  step('Interact with an Echo','Tap Like, Comment, ReEcho or Share on eligible content. A ReEcho preserves the original author. Undo ReEcho removes your copy from redistribution. Open the options menu to report content.','Community',['An original Echo','Like · Comment · ReEcho','Share'],1)
 ]},
 {id:'share', icon:'🖼️', name:'Text & Echo Cards', intro:'Share the original words as text or make a credited image from the same writing.', steps:[
  step('Open the Share menu','Find the written Echo and tap Share. Text and card options appear for your own writing or when the author allows them.','Share Echo',['Share written text','Share as Echo Card','Share link · Send in chat']),
  step('Choose a format','Select Share written text to send the original words. Select Share as Echo Card to generate an image with the original author’s name and username. Longer writing can fill numbered cards.','Echo Card',['Select a design','Show date','Share card · Download card'],2)
 ]},
 {id:'status', icon:'📸', name:'Status & video', intro:'Share short-lived updates and control who sees them.', steps:[
  step('Open Status','In Community, choose Status and create an update with text or supported media. Pick Only me, My contacts or Selected contacts before publishing.','Community',['Feed','Following','Status'],2),
  step('Publish and check your audience','Status expires after 24 hours. The owner can check permitted viewer and like information. Use video controls for covers, trims or captions when available.','New status',['Caption','Audience','Publish status'],1)
 ]},
 {id:'groups', icon:'👥', name:'Groups', intro:'Use a group as a shared workspace for conversations, announcements, tasks, polls, events and files.', steps:[
  step('Open the group workspace','Create or join a group, then open its details. The compact workspace shortcuts take you to Chat, Noticeboard, Tasks, Polls, Events and Library without crowding the screen.','Group workspace',['Chat','Noticeboard · Tasks','Polls · Events · Library'],1),
  step('Keep important information visible','Open Noticeboard for group announcements instead of letting them disappear in chat. Authorized group admins and moderators can post and manage announcements; members can review and acknowledge them.','Noticeboard',['Pinned announcement','Acknowledge','Announcement history'],1),
  step('Coordinate work and events','Use Tasks for assignments and progress, Events for meetings and attendance, and Polls to collect votes before a deadline. Access to create or manage items depends on group permissions.','Group workspace',['Tasks · Assignments','Events · Attendance','Polls · Voting'],1),
  step('Share useful group resources','Open Library to organize shared documents and files. Use Chat for discussion, and the workspace sections when information needs to stay organized and easy to find.','Library',['Group folders','Shared files','Open or download'],1),
  step('Manage members and alerts','Group details and settings provide member and invitation management for authorized admins. Mute a group if needed; notification preferences affect alerts, not your membership.','Group details',['Members and invitations','Mute notifications','Group settings'],2)
 ]},
 {id:'reminders', icon:'⏰', name:'Reminders & alerts', intro:'Set personal reminders, respond to shared ones and open linked notifications.', steps:[
  step('Set a reminder','Open You → Reminders or use the reminder icon. Tap Set reminder and confirm the time in your device’s local timezone.','Afri Remind',['Set reminder','Shared reminders and invitations','Enable phone alerts']),
  step('Share or respond','Use a chat’s reminder action to invite participants to a shared reminder. Invitees can accept or decline. Organizers can cancel it for everyone.','Shared reminder',['Tomorrow, 8:00','Accept reminder','Decline'],1),
  step('Check your inbox and phone settings','Tap the bell to open Notifications and select an item. Scheduled in-app delivery depends on the server job. Background phone alerts also require permission and an enabled provider.','Notifications',['Unread','Reminder invitation','Mark all read'],1)
 ]},
 {id:'market', icon:'🛍️', name:'Marketplace', intro:'Browse nearby items, manage listings, and track your orders.', steps:[
  step('Search the Market','Open Market and enter an item or choose a trading area. Where supported, add approximate public coordinates for Nearest first. Echo does not automatically collect your device location for this search.','Market',['Discover something local','In stock only','Choose trading area'],2),
  step('Review or list an item','Open a listing to see stock and seller details. Tap Sell something to list an item. On You → Businesses, use Post to marketplace from a published business you manage.','Listing',['View seller','Request an order','Report listing'],1),
  step('Manage the order or report a problem','Open Orders for the status of requests and purchases. A buyer can rate a seller after a completed order. Use Report listing for a concern, or Marketplace appeals for an eligible posting restriction. Live wallet transfers are unavailable.','Orders',['Order details','Rate seller','Marketplace appeals'])
 ]},
 {id:'safety', icon:'🛡️', name:'Safety, reports & family', intro:'Use consent-based family controls and report or block harmful interactions.', steps:[
  step('Block or report','Open a profile or the menu on an Echo or listing to report or block when offered. Select a reason and use You → Your reports to check the record.','Profile menu',['Report','Block','Cancel'],1),
  step('Set up a family link','Open You → Family safety and follow the invitation steps. Both sides must agree to link. An authorized guardian can manage the available contact, group and purchase restrictions.','Family safety',['Invite or accept link','Review restrictions','Unlink']),
  step('Review access','Either side can unlink. Family safety does not give a guardian access to private messages. Update your privacy controls or revoke a session if you are concerned.','You',['Family safety','Privacy','Signed-in devices'],2)
 ]},
 {id:'connection', icon:'📶', name:'Slow connection', intro:'Know when to wait, reconnect or use a saved copy.', steps:[
  step('Give signup time to finish','A slow connection can delay signup. If you see a waiting message, avoid making a second account. Restore the connection and use the retry option for the same signup attempt.','Create account',['Connecting…','Still working on a slow link','Retry the same attempt'],1),
  step('Retry a saved session','If reopening Echo shows a connection problem before sign-in finishes, reconnect and use Retry. If you are told the session ended, use your existing sign-in details.','Starting Echo',['Restoring your session','Connection unavailable','Retry'],2),
  step('Use saved media','Open You → Chat downloads for a previously downloaded copy. Wait for the network to return for new content or unfinished uploads. Check the result after reconnecting before sending again.','Chat downloads',['Pictures','Videos','Voice notes'])
 ]},
 {id:'language', icon:'🌍', name:'Language & translation', intro:'Choose the language used by the app and translate chat text on supported phones.', steps:[
  step('Choose your app language','Open You → Language. Select English, French or your phone language. The choice is saved for this device.','Language',['English','Français','Use phone language'],0),
  step('Translate a chat message','In a direct or group chat, long-press a text message and choose Translate when the option is available. The original message stays visible.','Chat message',['Original message','Translate','Translated text'],1),
  step('Know how translation works','The first translation may download a language model. On supported Android and iOS devices, translation runs on the device; the message text is not sent to a translation service.','Translation',['Download language model','Translate on device','Keep original visible'],1)
 ]},
 {id:'birthday', icon:'🎂', name:'Birthdays & gifts', intro:'Set a private birthday reminder and, where enabled, send a coin gift from your Echo Wallet.', steps:[
  step('Add your birthday','Open You → Birthday and choose your month and day. Echo stores the occasion without requiring you to share your birth year.','Birthday',['Choose month','Choose day','Save birthday'],2),
  step('Control group sharing','Birthday group sharing is off by default. If you enable it, the occasion can be shared with accepted members of your groups on the day.','Birthday settings',['Private by default','Share with groups','Turn sharing off'],0),
  step('Review a coin gift','Before confirming a gift, check the coin tier and exact currency price. The sender pays from their Echo Wallet; the 70/20/10 allocation is applied by the service when gifts are enabled.','Birthday gift',['Coin tier and price','Review wallet balance','Confirm gift'],1)
 ]},
 {id:'availability', icon:'ℹ️', name:'Feature availability', intro:'Understand which tools depend on app version, permissions and live services.', steps:[
  step('Check your build','Use You → About Echo and compare your build with the Downloads section above. Microphone, contact access and notifications depend on device permission and the app build.','About Echo',['App version','Terms','Privacy']),
  step('Check service-dependent features','Scheduled reminders, push, OTP and email recovery need configured providers or jobs. Live payments, creator payouts, identity verification and media calling are gated. Treat any release-specific availability as pending until confirmed.','Wallet & calls',['Gift catalogue','Call history','Provider availability'],2)
 ]}
];
