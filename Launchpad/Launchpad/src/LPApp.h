/*
 * Based on static decompilation of macOS Tahoe 26.0 beta 3 Dock.app
 * Launchpad, adapted and fixed up by a frontier coding agent.
 * See Bringup/REPRODUCTION.md and Bringup/SUBAGENT_BATCHES.md
 * to reproduce this pipeline with your favorite agent.
 */

#pragma once
#import "LPForwardDecls.h"
#import "LPRunnable.h"

@interface LPApp : LPRunnable
- (void)refreshAppearanceIcons;
- (id)initWithSQLStatement:(sqlite3_stmt *)stmt withColumn:(int *)col;
- (long long)storageType;
- (id)storageColumnForProperty:(id)property;
- (id)storageCreationProperties;
- (id)storageTable;
- (void)insertIntoStorage:(id)storage parent:(id)parent withOrder:(long long)order;
- (id)initWithURL:(id)url forScan:(unsigned int)scan;
- (id)snapshotForStorage:(BOOL)forStorage deepCopy:(BOOL)deepCopy;
- (BOOL)isApp;
- (BOOL)resolvesBookmarks;
- (BOOL)hasExtraPlugin;
- (BOOL)uiElement;
- (id)debugDescription;
- (void)updateInfoFromRunnable:(id)other;
- (void)loadImagesFromURL:(id)url mini:(unsigned long long)miniSize large:(unsigned long long)largeSize images:(id)block;
- (void)_updateFlags:(unsigned long long *)flagsOut forUninstalabilityAtURL:(id)url;
- (void)_updateFlagsForURL:(id)url andBundleInfo:(id)bundleInfo;
- (BOOL)_collectApplicationInfoForURL:(id)urlObj;
@end
