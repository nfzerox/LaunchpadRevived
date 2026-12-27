/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#pragma once
#import "LPForwardDecls.h"

@interface Springboard : NSObject
{
@public
    WALayerKitWindow * _window; // +0x8 (@"WALayerKitWindow")
    CALayer * _layer; // +0x10 (@"CALayer")
    CALayer * _backgroundLayer; // +0x18 (@"CALayer")
    ECTextLayer * _labelEditLayer; // +0x20 (@"ECTextLayer")
    ECSBSpringboard * _springboard; // +0x28 (@"ECSBSpringboard")
    unsigned long long _numberOfRowsPerPage; // +0x30 (Q)
    unsigned long long _numberOfColumnsPerPage; // +0x38 (Q)
    unsigned long long _iconSize; // +0x40 (Q)
    unsigned long long _miniIconSize; // +0x48 (Q)
    NSMutableSet * _observedItems; // +0x50 (@"NSMutableSet")
    NSMapTable * _itemToExtra; // +0x58 (@"NSMapTable")
    void * _dragRef; // +0x60 (^{OpaqueCoreDrag=II{DragTarget=QiI}{DragTarget=QiI}{CGPoint=dd}{CGPoint=dd}{CGPoint=dd}{CGPoint=dd}III{AEDesc=I^^{OpaqueAEDataStorageType}}IIIIiIIII{CGPoint=dd}C^{CGSRegionObject}{CGPoint=dd}^v^v^v{CGRect={CGPoint=dd}{CGSize=dd}}{CGRect={CGPoint=dd}{CGSize=dd}}ssss^{__CFRunLoopTimer}^{__CFRunLoopTimer}^{__CFRunLoopTimer}dfdiI{CGPoint=dd}^{__CFString}^{__CFDictionary}^{__CFDictionary}^v^?^?^vI^{OpaquePasteboardRef}^{OpaqueCoreDrag}^{__CFString}I^?^vq^{__CFDictionary}^{__CFDictionary}I{CGPoint=dd}^{__CFRunLoopTimer}^{__CFRunLoopTimer}ddq{CoreEnsembleInfo=^vi^{__CFRunLoop}III}{CoreWindowManagerInfo=^vI}^?^v^{__CFRunLoopTimer}d^?^v{CPSProcessSerNum=II}})
    double _savedItemLayerOpacity; // +0x68 (d)
    NSMapTable * _staleProperties; // +0x70 (@"NSMapTable")
    LPAppManager * _appManager; // +0x78 (@"LPAppManager")
    LPLayout * _appLayout; // +0x80 (@"LPLayout")
    LPRoot * _rootPage; // +0x88 (@"LPRoot")
    NSMutableSet * _itemsToRemove; // +0x90 (@"NSMutableSet")
    NSMutableSet * _delayedStoreItems; // +0x98 (@"NSMutableSet")
    double _startTime; // +0xa0 (d)
    dispatch_source_t _addTimer; // +0xa8 (@"NSObject<OS_dispatch_source>")
    dispatch_source_t _purgeItemsTimer; // +0xb0 (@"NSObject<OS_dispatch_source>")
    NSMutableArray * _searchPages; // +0xb8 (@"NSMutableArray")
    NSMutableArray * _gamePages; // +0xc0 (@"NSMutableArray")
    NSMutableSet * _appsWithDeletionAction; // +0xc8 (@"NSMutableSet")
    CALayer * _loadingContainerLayer; // +0xd0 (@"CALayer")
    ECShadowTextLayer * _loadingLayer; // +0xd8 (@"ECShadowTextLayer")
    CALayer * _desktopContainerLayer; // +0xe0 (@"CALayer")
    CALayer * _desktopLayer; // +0xe8 (@"CALayer")
    NSArray * _desktopFilters; // +0xf0 (@"NSArray")
    long long _currentFilter; // +0xf8 (q)
    unsigned int _openCount; // +0x100 (I)
    unsigned int _iconCacheOpenReferences; // +0x104 (I)
    unsigned int _axGenerationCount; // +0x108 (I)
    NSMutableDictionary * _axObservers; // +0x110 (@"NSMutableDictionary")
    NSString * _desktopLastUUID; // +0x118 (@"NSString")
    float _visibility; // +0x120 (f)
    BOOL _deferLayout; // +0x124 (B)
    BOOL _gesturing; // +0x125 (B)
    long long _gestureType; // +0x128 (q)
    unsigned int _lastDisplay; // +0x130 (I)
    unsigned int _visible:1; // +0x134
    unsigned int _autoHideWasEnabled:1; // +0x134
    unsigned int _forcedDockWindowToShow:1; // +0x134
    unsigned int _lastEventShouldBeHandledByDock:1; // +0x134
    unsigned int _editCancelled:1; // +0x134
    unsigned int _appAnimatingIn:1; // +0x134
    unsigned int _scanningComplete:1; // +0x134
    unsigned int _rebuildingModel:1; // +0x134
    unsigned int _isDraggingApp:1; // +0x135
    unsigned int _dragInDock:1; // +0x135
    unsigned int _dragEnteredDock:1; // +0x135
    unsigned int _desktopStale:1; // +0x135
    unsigned int _resumedDownloadingApp:1; // +0x135
    unsigned int _searching:1; // +0x135
    unsigned int _ensuringSize:1; // +0x135
    unsigned int _forcedDockHidden:1; // +0x135
    unsigned int _windowIsOrderedOn:1; // +0x136
    id _debugDumpNotification; // +0x138 (@)
    ECAXObserverStoreWrapper * _axObserverStore; // +0x140 (@"ECAXObserverStoreWrapper")
}
- (void)start;
- (id)init;
- (void)dealloc;
- (void)activate;
- (void)invalidate;
- (id)debugDump;
- (id)modalEventLayer;
- (BOOL)handlesModalDragEvents;
- (void)modalEventProcessed;
- (void)setVisibility:(float)arg1;
- (void)_showSpotlightBasedLaunchpad;
- (void)showForReason:(long long)arg1;
- (void)dismissForReason:(long long)arg1;
- (void)toggleForReason:(long long)arg1;
- (void)toggleForReason:(long long)arg1 slow:(char)arg2;
- (char)_shouldUseSlowMotionAnimations;
- (void)setVisible:(BOOL)arg1 reason:(id)arg2;
- (BOOL)editing;
- (void)setEditing:(BOOL)arg1;
- (BOOL)deleting;
- (void)setDeleting:(BOOL)arg1;
- (BOOL)dragging;
- (BOOL)searching;
- (id)gameResults;
- (unsigned int)display;
- (CGRect)totalScreenBounds;
- (id)allApps;
- (BOOL)layoutRTL;
- (void)setLayoutRTL:(BOOL)arg1;
- (id)flyWindow;
- (unsigned int)axGenerationCount;
- (id)axObserverStore;
- (void)_applyDesktopFilters;
- (float)backgroundBlurRadius:(BOOL)arg1;
- (BOOL)groupShown;
- (void)setGroupShown:(BOOL)arg1;
- (BOOL)filtersWithExcludeList;
- (void)orderWindowOn:(BOOL)arg1;
- (void)_showGamesGroup;
- (void)_desktopPictureChanged:(id)arg1;
- (void)_launchRunnable:(id)arg1 withImageRect:(CGRect)arg2 withEvent:(id)arg3;
- (void)prepareForEnterAnimation;
- (void)performEnterAnimation:(BOOL)arg1;
- (void)performExitAnimation:(BOOL)arg1;
- (void)cleanupAfterExitAnimation;
- (void)_cleanupBeforeExitAnimation;
- (void)cleanupBeforeExitAnimation;
- (void)_cleanupAfterExitAnimation:(id)arg1 openCount:(unsigned int)arg2;
- (void)_enterExitAnimation:(BOOL)arg1 slow:(BOOL)arg2;
- (id)_newDesktopLayer;
- (void)layout;
- (void)iconSizesChanged;
- (BOOL)handleEvent:(id)arg1;
- (int)handleDragEvent:(void *)arg1 type:(long long)arg2;
- (void)displayChanged;
- (void)scaleFactorChanged;
- (id)zoomFactorsPrefKey;
- (void)zoomFactorChanged:(double)arg1;
- (void)_handleInitialSourceScanCompletion;
- (void)observeValueForKeyPath:(id)arg1 ofObject:(id)arg2 change:(id)arg3 context:(void *)arg4;
- (void)checkAndUpdateIfDisplayChanged;
- (void)regionOrHiddenAppEligibilityChanged:(id)arg1;
- (void)purgeItemContentsLater;
- (void)_setVisible:(BOOL)arg1 reason:(id)arg2;
- (void)setVisible:(BOOL)arg1 slow:(BOOL)arg2 reason:(id)arg3;
- (BOOL)handleRunnableOpen:(id)arg1 atURL:(id)arg2 fromFrame:(CGRect)arg3 toFrame:(CGRect *)arg4;
- (void)performOpenAnimationForRunnable:(id)arg1 withImage:(id)arg2 atFrame:(CGRect)arg3 toFrame:(CGRect)arg4;
- (void)uninstallRunnable:(id)arg1 withResult:(id)arg2;
- (void)flyStoreIconBegin;
- (void)flyStoreIconComplete;
- (void)bounceDockIcon;
- (void)initialSetupComplete;
- (void)processPendingUpdates;
- (void)updateDesktopImages;
- (BOOL)leftMouseDown:(id)arg1;
- (BOOL)keyDown:(id)arg1;
- (BOOL)keyUp:(id)arg1;
- (BOOL)flagsChanged:(id)arg1;
- (void)lostKeyFocus:(id)arg1;
- (BOOL)hasActiveDeletionAction;
- (void)extendDeletionAuthCooldown:(double)seconds;
- (id)valueForKey:(id)arg1 ofItem:(id)arg2 withInfo:(id)arg3;
- (void)setValue:(id)arg1 forKey:(id)arg2 ofItem:(id)arg3;
- (void)moveItem:(id)arg1 toIndex:(unsigned long long)arg2 onPage:(id)arg3;
- (void)removeItem:(id)arg1 onPage:(id)arg2;
- (void)removePage:(id)arg1;
- (id)addPage;
- (id)addPageToGroup:(id)arg1;
- (void)removePage:(id)arg1 fromGroup:(id)arg2;
- (void)moveItem:(id)arg1 toIndex:(unsigned long long)arg2 ofGroup:(id)arg3 onPage:(id)arg4;
- (id)rootLayerForGroups;
- (id)makeGroupUsingItem:(id)arg1 withItem:(id)arg2 atIndex:(unsigned long long)arg3 onPage:(id)arg4;
- (id)pagesOfGroup:(id)arg1;
- (void)performChanges:(id)arg1;
- (BOOL)canMakeGroupUsingItem:(id)arg1 withItem:(id)arg2;
- (id)nameForGroupUsingItem:(id)arg1 withItem:(id)arg2;
- (void)_axPostNotification:(id)arg1 forClientGroupItem:(id)arg2;
- (void)groupShownForItem:(id)arg1 atIndex:(unsigned long long)arg2;
- (void)groupHiddenForItem:(id)arg1 atIndex:(unsigned long long)arg2;
- (id)rootLayerForDragging;
- (void)didBeginDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3;
- (BOOL)didDragItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3;
- (BOOL)willEndDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3;
- (void)didEndDragOfItem:(id)arg1 withEvent:(id)arg2 andLayer:(id)arg3;
- (void)dragOfItemCompleted;
- (void)cancelDragOfItem:(id)arg1 andLayer:(id)arg2;
- (id)rootLayerForAlertPanel;
- (BOOL)shouldPresentAlertPanelForAction:(id)arg1 ofItem:(id)arg2 withEvent:(id)arg3;
- (id)alertPanelMessageForAction:(id)arg1 ofItem:(id)arg2;
- (id)alertPanelInfoForAction:(id)arg1 ofItem:(id)arg2;
- (void)willChangeToPage:(id)arg1;
- (void)didChangeToPage:(id)arg1;
- (BOOL)isStoreAppForThisLaunchpad:(id)arg1;
- (void)performActionForItem:(id)arg1 withEvent:(id)arg2 sender:(id)arg3;
- (void)performRemoveActionForItem:(id)arg1 withEvent:(id)arg2 sender:(id)arg3;
- (void)cancelActionWithEvent:(id)arg1 sender:(id)arg2;
- (double)getZoomFactorFromPrefs;
- (void)_ensureIconSizes;
- (void)_requestImagesForRunnable:(id)arg1;
- (BOOL)registerObservationOfItem:(id)arg1;
- (BOOL)unregisterObservationOfItem:(id)arg1;
- (void)_addItemsToNextAvailableSpace:(id)arg1 firstPage:(id *)arg2;
- (void)_addUnplacedItems;
- (void)_postChangedNotification;
- (void)_runnableAdded:(id)arg1;
- (void)_runnableRemoved:(id)arg1;
- (void)_addItemToRemove:(id)arg1;
- (void)_removeAllRemovedItems;
- (void)_doAnimationToLaunchPadIcon:(id)arg1;
- (void)_doFlyAnimationIntoSpringboard:(id)arg1;
- (void)_appStorePurchaseStarted:(id)arg1;
- (void)_processCompleteStoreItems;
- (void)_appStorePurchaseDone:(id)arg1;
- (void)_appStoreLoginRequested:(id)arg1;
- (void)_appManagerInvalidated:(id)arg1;
- (void)_displayLoadingLayer;
- (void)_removeLoadingLayer;
- (void)_checkPurgatoryItemsAndAddBackIn;
- (void)_setupApplicationSources:(BOOL)arg1;
- (void)_rebuildStateFromDisk;
- (void)refreshAppearanceIcons;
- (void)clearIconCache;
- (void)_refreshItem:(id)arg1 property:(id)arg2;
- (void)_uninstallRunnable:(id)arg1;
- (unsigned long long)_wordFromTitle:(id)arg1 matchesTerm:(id)arg2;
- (id)searchResultsForTerm:(id)arg1;
- (void)searchTextChanged:(id)arg1;
- (void)searchTextCleared;
- (void)selectionWillChangeFromItem:(id)arg1 toItem:(id)arg2 inPager:(id)arg3;
- (void)selectionDidChangeFromItem:(id)arg1 toItem:(id)arg2 inPager:(id)arg3;
- (void)performAction;
- (void)performCancel;
- (void)navigate:(long long)arg1;
- (id)containerWindow;
- (id)ecspringboard;
- (id)layer;
- (id)rootGroup;
- (float)visibility;
- (BOOL)visible;
- (BOOL)gesturing;
- (BOOL)deferLayout;
- (void)setDeferLayout:(BOOL)arg1;
@end
