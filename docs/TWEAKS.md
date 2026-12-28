# WinForge Tweaks Reference

Auto-generated from `config/tweaks.json` (121 tweaks) via `python tools/generate_tweaks_doc.py`. Every registry change is backed up to `%TEMP%\WinForge\backups\` before applying and can be rolled back with `-RestoreSnapshot`, `-RestoreUndo`, or `-Revert`.

| ID | Category | Title | Default | Reversible | Description |
| --- | --- | --- | :---: | :---: | --- |
| `FC_DisableFileExplorerAds` | Ads | Disable File Explorer Ads | Yes | Yes | Disables sync provider notifications (OneDrive ads) in the File Explorer status bar. |
| `FC_DisableFinishSetupAds` | Ads | Disable Finish Setup Ads | Yes | Yes | Stops Windows from showing setup prompts and ads after user profile creation. |
| `FC_DisableLockScreenAds` | Ads | Disable Lock Screen Ads | Yes | Yes | Removes Windows Spotlight ads and overlay from the lock screen. |
| `FC_DisablePersonalizedAds` | Ads | Disable Personalized Ads | Yes | Yes | Turns off the advertising ID used for personalized ads across apps. |
| `FC_DisableSearchHighlights` | Ads | Disable Search Highlights | Yes | Yes | Removes daily search box doodles, trending banners, and promotional highlights from the Windows search bar. |
| `FC_DisableSettingsAppAds` | Ads | Disable Settings App Ads | Yes | Yes | Removes Microsoft account, Office, and app suggestions from the Settings app. |
| `FC_DisableStartAccountNotifications` | Ads | Disable Start Menu Account Notifications | Yes | Yes | Hides Microsoft account sign-in badges and backup notifications on the Start menu profile icon. (Windows 11 only) |
| `FC_DisableStartMenuAds` | Ads | Disable Start Menu Ads | Yes | Yes | Removes app recommendations and ads from the Start menu (Windows 11). |
| `FC_DisableTailoredExperiences` | Ads | Disable Tailored Experiences | Yes | Yes | Prevents Microsoft from using diagnostic data to show personalized tips, ads, and recommendations. |
| `FC_DisableTipsandSuggestions` | Ads | Disable Tips and Suggestions | Yes | Yes | Turns off Windows tips and suggestions that appear on the lock screen and in notifications. |
| `FC_DisableWelcomeExperienceAds` | Ads | Disable Welcome Experience Ads | Yes | Yes | Hides the "What's new" and welcome experience after Windows updates. |
| `WinForge_DisableConsumerFeatures` | Ads | Disable Windows Consumer Features | Yes | Yes | Blocks Microsoft Store sponsored app auto-installs, Start promotions, and Windows soft-landing tips. |
| `FC_DisableAIServiceAutostart` | AI | Disable AI Service Autostart | No | Yes | Sets the Windows AI fabric service to start on demand instead of with Windows. Features that need it still start it, they just no longer hold memory from boot. |
| `FC_DisableChromeAIFeatures` | AI | Disable Chrome AI Features | No | Yes | Turns off the Gemini parts of Google Chrome through the policies Google documents, including the local model, history search and the AI entries in the address bar. |
| `FC_DisableClickToDo` | AI | Disable Click To Do | Yes | Yes | Turns off the Click To Do overlay, which offers AI actions on whatever is on screen when you hold the Windows key and click. Selecting and copying works as before. |
| `FC_DisableCopilotonTaskbar` | AI | Disable Copilot on Taskbar | Yes | Yes | Removes the Copilot button from the taskbar via policy. |
| `FC_DisableEdgeAIFeatures` | AI | Disable Edge AI Features | Yes | Yes | Turns off the Copilot parts of Microsoft Edge, including the page content the browser would hand to the assistant, the Copilot chat icon, AI history search and the local language model. |
| `FC_DisableNotepadAIFeatures` | AI | Disable Notepad AI Features | Yes | Yes | Removes the Copilot entries from Notepad, so Rewrite and Summarize no longer send text away. |
| `FC_DisablePaintAIFeatures` | AI | Disable Paint AI Features | Yes | Yes | Removes cloud/generative AI features (Cocreator, Image Creator, Generative Fill, Generative Erase) from Paint while keeping local Remove Background and all other tools. |
| `FC_DisableRecall` | AI | Disable Recall | Yes | Yes | Keeps Recall off on a Copilot+ PC. Recall takes a picture of the screen every few seconds and makes it searchable. This blocks both turning it on and the analysis behind it. |
| `FC_DisableSearchBoxSuggestions` | AI | Disable Search Box Suggestions | Yes | Yes | Turns off web-based suggestions in the Start menu search box for privacy. |
| `FC_DisableBingSearchinStartMenu` | Appearance | Disable Bing Search in Start Menu | Yes | Yes | Stops the Start menu from sending typed search queries to Bing/the web. |
| `FC_DisableLockScreen` | Appearance | Disable Lock Screen | No | Yes | Skips the lock screen and goes directly to the sign-in screen on wake. |
| `FC_DisableSnapAssistFlyout` | Appearance | Disable Snap Assist Flyout | No | Yes | Disables the snap layout flyout that appears when hovering over the maximize button. |
| `FC_DisableSnapLayoutsWhenDragging` | Appearance | Disable Snap Layouts When Dragging | No | Yes | Stops the layout bar from dropping down when you drag a window to the top edge of the screen. Dragging into a corner still snaps. |
| `FC_DisableSnapSuggestions` | Appearance | Disable Snap Suggestions | No | Yes | After snapping a window, Windows offers the remaining windows for the free half of the screen. This turns that offer off. The layouts on the maximize button are a separate setting. |
| `FC_DisableStartMenuPhoneCompanion` | Appearance | Disable Start Menu Phone Companion | Yes | Yes | Hides the phone companion panel that Windows 11 opens on the right side of the Start menu. Same result as the toggle under Settings > Personalization > Start > Companions. |
| `FC_DisableTransparencyEffects` | Appearance | Disable Transparency Effects | No | Yes | Turns off the translucent taskbar, Start menu and window backgrounds. The surfaces become solid, which costs the composer less work on weak graphics. |
| `FC_EnableClassicContextMenus` | Appearance | Enable Classic Context Menus | No | Yes | Restores the full Windows 10-style right-click context menu in Windows 11. (Windows 11 only) |
| `FC_EnableDarkMode` | Appearance | Enable Dark Mode | No | Yes | Switches Windows and its apps to the dark colour scheme. The shipped default theme sets both to light, which is what resetting puts back. |
| `FC_HideEdgeTabsinAltTab` | Appearance | Hide Edge Tabs in Alt Tab | Yes | Yes | Keeps Alt Tab to open windows and leaves the browser tabs out of it, so the switcher no longer fills up with pages. |
| `FC_HideSettingsHomePage` | Appearance | Hide Settings Home Page | Yes | Yes | Removes the Home page from the Settings app, so it opens on System and shows no recommendation cards. WinForge merges this token into any existing SettingsPageVisibility list instead of overwriting it. |
| `FC_SetStartMenutoMorePinsLayout` | Appearance | Set Start Menu to More Pins Layout | Yes | Yes | Sets the Windows 11 Start menu to show more pinned apps and fewer recommendations. |
| `FC_ShowMostUsedAppsinStartMenu` | Appearance | Show Most Used Apps in Start Menu | No | Yes | Forces the Most Used list in the Start menu to stay visible. The policy takes 1 for show and 2 for hide; without it the switch in Settings decides. |
| `FC_DisableEdgeBackgroundMode` | Edge | Disable Edge Background Mode | Yes | Yes | Stops Microsoft Edge from pre-launching or staying resident in the background after closing all browser windows. |
| `FC_DisableEdgeBrowserSignin` | Edge | Disable Edge Browser Sign-in | Yes | Yes | Prevents Microsoft Edge from prompting users to sign in with a Microsoft account. |
| `FC_DisableEdgeCollections` | Edge | Disable Edge Collections | Yes | Yes | Disables the Collections feature in Microsoft Edge. |
| `FC_DisableEdgeDefaultBrowserPrompt` | Edge | Disable Edge Default Browser Prompt | Yes | Yes | Stops Edge from prompting users to set it as the default browser. |
| `FC_DisableEdgeDefaultTopSites` | Edge | Disable Edge Default Top Sites | Yes | Yes | Hides default top site shortcuts (e.g. MSN, Office) on the Edge new tab page. |
| `FC_DisableEdgeFirstRunExperience` | Edge | Disable Edge First Run Experience | Yes | Yes | Skips the welcome/first-run page that appears after a fresh Edge install or update. |
| `FC_DisableEdgeGamerMode` | Edge | Disable Edge Gamer Mode | Yes | Yes | Disables the Gamer Mode feature in Microsoft Edge. |
| `FC_DisableEdgeHubsSidebar` | Edge | Disable Edge Hubs Sidebar | Yes | Yes | Removes the Hubs sidebar (Discover, Tools, etc.) from Microsoft Edge. |
| `FC_DisableEdgeImportonLaunch` | Edge | Disable Edge Import on Launch | Yes | Yes | Prevents Edge from showing the import data dialog on each launch. |
| `FC_DisableEdgeNewTabQuickLinks` | Edge | Disable Edge New Tab Quick Links | Yes | Yes | Hides quick link shortcuts on the Edge new tab page. |
| `FC_DisableEdgeShoppingAssistant` | Edge | Disable Edge Shopping Assistant | Yes | Yes | Turns off the price comparison and shopping assistant sidebar in Edge. |
| `FC_DisableEdgeStartupBoost` | Edge | Disable Edge Startup Boost | Yes | Yes | Turns off Edge Startup Boost which keeps Edge running in the background after closing. |
| `FC_DisableEdgeUserFeedback` | Edge | Disable Edge User Feedback | Yes | Yes | Prevents users from submitting feedback to Microsoft from Edge. |
| `FC_HideDriveLetters` | Explorer | Hide Drive Letters | No | Yes | Shows drive names without the letter in front, so This PC reads Windows instead of Windows (C:). The letters keep working everywhere you type a path. |
| `FC_HideDuplicateRemovableDrives` | Explorer | Hide Duplicate Removable Drives | Yes | Yes | Removes the second entry a USB stick gets in the navigation pane, where it already stands under This PC. |
| `FC_HideGalleryfromNavigationPane` | Explorer | Hide Gallery from Navigation Pane | Yes | Yes | Takes the Gallery entry out of the navigation pane. Your photos stay where they are. |
| `FC_HideHomefromNavigationPane` | Explorer | Hide Home from Navigation Pane | No | Yes | Takes the Home entry out of the navigation pane, the one that lists recent and recommended files. |
| `FC_HideOneDrivefromNavigationPane` | Explorer | Hide OneDrive from Navigation Pane | Yes | Yes | Takes the OneDrive entry out of the navigation pane. Nothing is unlinked and nothing is deleted, the folder is only no longer pinned there. |
| `FC_OpenFileExplorerinThisPC` | Explorer | Open File Explorer in This PC | Yes | Yes | Opens File Explorer on This PC instead of Home, so the drives are the first thing you see. |
| `FC_RemoveGiveAccessTofromContextMenu` | Explorer | Remove Give Access To from Context Menu | Yes | Yes | Removes the sharing submenu from the right click menu of files, folders and drives. Sharing itself keeps working through the Properties dialog. |
| `FC_RemoveIncludeinLibraryfromContextMenu` | Explorer | Remove Include in Library from Context Menu | Yes | Yes | Removes the library entry from the right click menu of folders. The libraries themselves stay. |
| `FC_ShowFileExtensions` | Explorer | Show File Extensions | Yes | Yes | Shows the file type at the end of every name, which is how you see that an invoice.pdf.exe is a program. |
| `FC_ShowHiddenFilesandFolders` | Explorer | Show Hidden Files and Folders | No | Yes | Shows files and folders Windows keeps out of sight. System files stay hidden, those have a switch of their own. |
| `FC_DisableGameBar` | Gaming | Disable Game Bar | No | Yes | Stops the Game Bar overlay from opening on Win+G and from greeting you when a game starts. Game Mode itself is untouched. |
| `FC_DisableGameDVR` | Gaming | Disable Game DVR | No | Yes | Disables Xbox Game DVR background recording which can reduce gaming performance and CPU usage. |
| `FC_DisablePowerThrottling` | Gaming | Disable Power Throttling | Yes | Yes | Disables Power Throttling so the CPU runs at full speed for all processes, improving performance. |
| `FC_OptimizeVisualEffectsforPerformance` | Gaming | Optimize Visual Effects for Performance | No | Yes | Switches off the window, taskbar and peek animations and the window contents while dragging. The Performance Options dialog then shows Custom, because that is what it is. |
| `WinForge_UltimatePerformance` | Performance | Enable Ultimate Performance Power Plan | No | Yes | Activates Ultimate Performance (reusing localized schemes without duplicates), tunes AC knobs (disables USB selective suspend, disk sleep, PCIe ASPM, Wi-Fi power saving; sets CPU min/max & core parking to 100%), and verifies active scheme. DC battery settings remain untouched. |
| `FC_DisableActivityHistory` | Privacy | Disable Activity History | Yes | Yes | Stops Windows from recording activities (apps opened, files used) for the Timeline feature. |
| `FC_DisableAppLaunchTracking` | Privacy | Disable App Launch Tracking | Yes | Yes | Prevents Windows from tracking which apps you launch for personalized Start menu suggestions. |
| `FC_DisableFindMyDevice` | Privacy | Disable Find My Device | No | Yes | Stops Windows from reporting this device's location so it can be found from a Microsoft account. You lose that way of locating a stolen laptop. |
| `FC_DisableLocationTracking` | Privacy | Disable Location Tracking | No | Yes | Disables the Windows location service for all apps on the device. |
| `FC_DisableLockScreenSlideshow` | Privacy | Disable Lock Screen Slideshow | Yes | Yes | Disables the lock screen slideshow that can use personal photos. |
| `FC_DisableNarratorOnlineServices` | Privacy | Disable Narrator Online Services | Yes | Yes | Prevents Windows Narrator from sending data to Microsoft online services. |
| `FC_DisableNotificationBanners` | Privacy | Disable Notification Banners | No | Yes | Silences the pop-up banners from apps and from Windows itself. The notification centre still collects them, so nothing is lost, it just stops interrupting. |
| `FC_DisableOnlineSpeechRecognition` | Privacy | Disable Online Speech Recognition | Yes | Yes | Turns off cloud-based speech recognition and input personalization. |
| `FC_DisableSilentAppInstallation` | Privacy | Disable Silent App Installation | Yes | Yes | Stops Windows from silently installing suggested apps in the background. |
| `FC_DisableWindowsErrorReporting` | Privacy | Disable Windows Error Reporting | Yes | Yes | Prevents Windows from collecting and sending application crash dumps and error reports to Microsoft. |
| `FC_DisableWindowsSpotlightLockScreen` | Privacy | Disable Windows Spotlight Lock Screen | Yes | Yes | Turns off Windows Spotlight which shows Microsoft-curated images and tips on the lock screen. |
| `FC_ReduceDiagnosticData` | Privacy | Reduce Diagnostic Data | No | Yes | Limits Windows diagnostic and telemetry data sent to Microsoft to the minimum allowed level. |
| `WinForge_DisableCompatibilityTelemetry` | Privacy | Disable Compatibility & CEIP Telemetry | Yes | Yes | Disables Application Compatibility Telemetry (CompatTelRunner / AIT / Inventory) and the Customer Experience Improvement Program. |
| `WinForge_DisableDeliveryOptimizationP2P` | Privacy | Disable Delivery Optimization P2P | Yes | Yes | Stops Windows Update from uploading cached update packages to other PCs over the internet or local network (DODownloadMode=0). |
| `WinForge_DisableRemoteAssistance` | Privacy | Disable Remote Assistance | Yes | Yes | Disables Windows Remote Assistance invitations to reduce exposed remote support surfaces. |
| `WPFTweaksHiber` | Privacy | Hibernation - Disable | No | Yes | Hibernation is really meant for laptops as it saves what's in memory before turning the PC off. It really should never be used. |
| `WPFTweaksTelemetry` | Privacy | Telemetry - Disable | Yes | Yes | Disables Microsoft Telemetry. |
| `WPFTweaksWPBT` | Privacy | Windows Platform Binary Table (WPBT) - Disable | Yes | Yes | If enabled, WPBT allows your computer vendor to execute programs at boot time, such as anti-theft software, software drivers, as well as force install software without user consent. Poses potential security risk. |
| `FC_DisableAutomaticDeviceEncryption` | System | Disable Automatic Device Encryption | No | Yes | Stops Windows from switching on device encryption by itself during setup or the first sign-in with a Microsoft account. A drive that is already encrypted stays that way, so decrypt it yourself if that is what you want. |
| `FC_DisableEnhancePointerPrecision` | System | Disable Enhance Pointer Precision | No | Yes | Turns off mouse acceleration, so the same hand movement always covers the same distance on screen. The three values belong together and Windows reads them when you sign in. |
| `FC_DisableHibernation` | System | Disable Hibernation | No | Yes | Disables hibernation, which drops hiberfil.sys and frees as much disk space as you have RAM. Fast Startup uses the same file and is switched off along with it, so the next boot is a full one. |
| `FC_DisableNetworkThrottling` | System | Disable Network Throttling | Yes | Yes | Removes the Windows multimedia networking throttle that can limit network throughput for background tasks. |
| `FC_DisableStickyKeysShortcut` | System | Disable Sticky Keys Shortcut | Yes | Yes | Stops five presses of Shift from offering Sticky Keys, the prompt that interrupts games and typing. Sticky Keys itself stays available in the accessibility settings. |
| `FC_DisableStorageSense` | System | Disable Storage Sense | No | Yes | Stops Storage Sense from emptying the recycle bin and the Downloads folder on its own schedule. This is written as a policy, so the switch in Settings is greyed out afterwards. |
| `FC_EnableLongPaths` | System | Enable Long Paths | Yes | Yes | Lifts the 260 character path limit for programs whose manifest declares long path support. Programs read the value once at start, so only a restart makes it apply everywhere. |
| `FC_OptimizeMultimediaCPUPriority` | System | Optimize Multimedia CPU Priority | Yes | Yes | Reserves 10% of CPU time for background tasks instead of the Windows default of 20%, giving more headroom to games and multimedia. If your current value is already below 10, applying this will reduce priority. |
| `FC_ReduceMenuShowDelay` | System | Reduce Menu Show Delay | Yes | Yes | Sets the submenu hover delay to 10ms. Windows default is 400ms. If your current value is already below 10ms, applying this will increase it. |
| `FC_ShowBSODDetails` | System | Show BSOD Details | Yes | Yes | Displays technical details (stop code, parameters) on Blue Screen of Death instead of the smiley face. |
| `FC_ShowVerboseStatusMessages` | System | Show Verbose Status Messages | No | Yes | Shows detailed startup and shutdown status messages instead of the generic "Please wait..." screen. |
| `FC_SpeedUpShutdown` | System | Speed Up Shutdown | Yes | Yes | Reduces the time Windows waits for services to stop on shutdown from 5000ms to 2500ms. |
| `WinForge_DisableAutoPlay` | System | Disable AutoPlay for All Media & Devices | Yes | Yes | Prevents Windows from automatically running or opening removable drives, optical discs, and media devices on insertion. |
| `WinForge_DisableFastStartup` | System | Disable Fast Startup | Yes | Yes | Turns off Windows Fast Startup (hybrid shutdown) so Shutdown performs a full clean kernel reboot without keeping stale driver/session state. |
| `WinForge_EnableNumLockOnBoot` | System | Enable NumLock on Boot | Yes | Yes | Automatically turns NumLock on at the Windows sign-in screen and desktop boot. |
| `WPFTweaksDisableBGapps` | System | Background Apps - Disable | No | Yes | Disables all Microsoft Store apps from running in the background, which has to be done individually since Windows 11. |
| `WPFTweaksDisableIPv6` | System | IPv6 - Disable | No | Yes | Disables IPv6. |
| `WPFTweaksEdgeDebloat` | System | Microsoft Edge - Debloat | Yes | Yes | Disables various telemetry options, popups, and other annoyances in Edge. |
| `WPFTweaksStorage` | System | Storage Sense - Disable | No | Yes | Storage Sense deletes temp files automatically. |
| `WPFTweaksUTC` | System | Date & Time - Set Time to UTC | No | Yes | Essential for computers that are dual booting. Fixes the time sync with Linux systems. |
| `WPFTweaksWindowsAI` | System | Windows AI - Disable And Remove | Yes | Yes | Removes and disables all AI features/packages |
| `FC_AlignTaskbarLeft` | Taskbar | Align Taskbar Left | No | Yes | Moves the taskbar icons back to the left edge, where they stood up to Windows 10. The default profile carries no value for this, so resetting removes it and leaves the decision to Windows. |
| `FC_AlwaysShowAllTrayIcons` | Taskbar | Always Show All Tray Icons | No | Yes | Shows all notification area icons instead of hiding them behind the ^ arrow. (Windows 10 only) |
| `FC_DisableNewsandInterests` | Taskbar | Disable News and Interests | Yes | Yes | Removes the weather/news widget from the Windows 10 taskbar. (Windows 10 only) |
| `FC_DisableWidgets` | Taskbar | Disable Windows 11 Widgets | Yes | Yes | Disables the Windows 11 Widgets board and taskbar entry via system policy. (Windows 11 only) |
| `FC_EnableEndTaskonTaskbar` | Taskbar | Enable End Task on Taskbar | Yes | Yes | Adds an "End Task" option to the taskbar right-click menu for quick process termination. (Windows 11 only) |
| `FC_HideSearchfromTaskbar` | Taskbar | Hide Search from Taskbar | No | Yes | Removes the search from the taskbar completely, field and icon alike. Search still opens from the Start menu or with Win+S. |
| `FC_HideTaskViewButton` | Taskbar | Hide Task View Button | No | Yes | Removes the Task View button from the taskbar. |
| `FC_RemoveMeetNowButton` | Taskbar | Remove Meet Now Button | Yes | Yes | Hides the Meet Now (video call) button from the system tray. (Windows 10 only) |
| `FC_ReturntoLastActiveWindowonClick` | Taskbar | Return to Last Active Window on Click | No | Yes | Clicking a grouped taskbar button brings back the window you used last instead of opening the thumbnail row. Hovering still shows all windows of the group. |
| `FC_ShowSearchIconOnly` | Taskbar | Show Search Icon Only | No | Yes | Shrinks the search field to a single icon, which gives the taskbar back the width without hiding search entirely. |
| `FC_UseSmallTaskbarIcons` | Taskbar | Use Small Taskbar Icons | No | Yes | Reduces taskbar icon size for a more compact taskbar. (Windows 10 only) |
| `WinForge_ShowSecondsInClock` | Taskbar | Show Seconds in Taskbar Clock | No | Yes | Displays seconds in the Windows taskbar system tray clock (HH:MM:SS). |
| `FC_DoNotDownloadDeviceIconsandInfo` | Updates | Do Not Download Device Icons and Info | Yes | Yes | Stops Windows from fetching icons, names and app suggestions for newly connected hardware. Devices still work, they just show a generic icon. |
| `FC_DoNotIncludeDriversinUpdates` | Updates | Do Not Include Drivers in Updates | No | Yes | Leaves driver updates out of Windows Update, so a working driver is not replaced behind your back. |
| `FC_DoNotInstallUpdatesEarly` | Updates | Do Not Install Updates Early | Yes | Yes | Turns off "get the latest updates as soon as they are available", so this pc waits for the regular rollout instead of taking the first wave. |
| `FC_DoNotRestartDevicesAutomatically` | Updates | Do Not Restart Devices Automatically | Yes | Yes | Blocks the automatic restart that Windows schedules after an update outside active hours. |
| `FC_DownloadUpdatesButAskBeforeInstalling` | Updates | Download Updates But Ask Before Installing | No | Yes | Keeps downloading updates but waits for your click to install them, instead of installing on its own schedule. |
| `FC_DownloadUpdatesOnlyFromMicrosoft` | Updates | Download Updates Only From Microsoft | No | Yes | Switches Delivery Optimization to Microsoft servers only, so this pc neither pulls update parts from nor serves them to other machines. |
| `FC_KeepUpdatePauseAvailable` | Updates | Keep Update Pause Available | Yes | Yes | Raises the pause limit so Settings offers the long "pause updates" periods instead of only one week. |
| `FC_NeverRestartWhileSignedIn` | Updates | Never Restart While Signed In | Yes | Yes | Stops Windows from rebooting on its own to finish an update while someone is still signed in. |
