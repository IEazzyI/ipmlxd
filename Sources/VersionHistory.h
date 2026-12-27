// History.txt is packaged with the app. Build numbers disambiguate reused versions.
@interface IDEVersionHistory : UITableViewController <UISearchResultsUpdating>
@property(nonatomic,copy) NSArray<NSArray<NSString *> *> *entries;
@property(nonatomic,copy) NSArray<NSArray<NSString *> *> *visibleEntries;
@end

@implementation IDEVersionHistory
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=AIText(@"История версий",@"Version history");
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeHistory)];
    NSString *path=[NSBundle.mainBundle pathForResource:@"History" ofType:@"txt"];
    NSString *text=path?[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nullptr]:nil;
    NSMutableArray *entries=[NSMutableArray array];
    for(NSString *line in [text componentsSeparatedByString:@"\n"]){
        NSArray *parts=[line componentsSeparatedByString:@"|"];
        if(parts.count==4)[entries addObject:parts];
    }
    self.entries=entries;
    UISearchController *search=[[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation=NO;
    search.searchBar.placeholder=AIText(@"Версия, сборка или изменение",@"Version, build or change");
    search.searchResultsUpdater=self;
    self.navigationItem.searchController=search;
    self.navigationItem.hidesSearchBarWhenScrolling=NO;
    self.definesPresentationContext=YES;
    self.tableView.rowHeight=UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight=155;
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    [self updateSearchResultsForSearchController:search];
}
- (void)closeHistory {
    [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)search {
    NSString *query=[search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray *matches=[NSMutableArray array];
    for(NSArray *row in self.entries){
        if(!query.length || [[row componentsJoinedByString:@" "] localizedCaseInsensitiveContainsString:query])[matches addObject:row];
    }
    self.visibleEntries=matches;
    if(matches.count)self.tableView.backgroundView=nil;
    else {
        UILabel *label=[UILabel new];label.textAlignment=NSTextAlignmentCenter;label.numberOfLines=0;
        label.textColor=UIColor.secondaryLabelColor;
        label.text=self.entries.count?AIText(@"Ничего не найдено",@"No results"):AIText(@"История недоступна",@"History unavailable");
        self.tableView.backgroundView=label;
    }
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleEntries.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"Version"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Version"];
    NSArray<NSString *> *row=self.visibleEntries[indexPath.row];
    BOOL installed=[row[0] isEqual:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"]];
    UIListContentConfiguration *content=[UIListContentConfiguration subtitleCellConfiguration];
    content.text=[NSString stringWithFormat:AIText(@"%@ · сборка %@%@",@"%@ · build %@%@"),row[1],row[0],installed?AIText(@" · Установлена",@" · Installed"):@""];
    content.textProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    content.textProperties.numberOfLines=0;
    content.textProperties.color=installed?UIColor.systemGreenColor:UIColor.labelColor;
    content.secondaryText=row[RussianUI()?2:3];
    content.secondaryTextProperties.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    content.secondaryTextProperties.numberOfLines=0;
    content.secondaryTextProperties.color=UIColor.secondaryLabelColor;
    content.textToSecondaryTextVerticalPadding=8;
    cell.contentConfiguration=content;cell.selectionStyle=UITableViewCellSelectionStyleNone;
    return cell;
}
@end
