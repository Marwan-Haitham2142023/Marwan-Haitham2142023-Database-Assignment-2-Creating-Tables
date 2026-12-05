# NOTES - BidNile (Database Design & SQL Server DDL)

## 1. Schemas, their tables, and why

| Schema | Tables | Why |
|---|---|---|
| **Membership** | City, Member, Wallet | The people side: where they live, who they are, their money. |
| **Logistics** | Warehouse, Employee | The physical side: warehouses and the staff who run them. |
| **Catalog** | Category, Item, ItemPhoto | What is for sale and how it is described. |
| **Bidding** | Auction, Bid, AuctionFollow | How items are sold. (AuctionFollow moves to the new **Marketing** schema in 3.12.) |

### Relationship types

| Type | Where in BidNile | How it is mapped |
|---|---|---|
| **1:1** | Member - Wallet; Member - Employee | The child's PK is also the FK to Member (shared primary key): `Wallet.MemberId`, `Employee.MemberId`. That makes a second wallet or a shared wallet impossible. |
| **1:N** | City - Member, City - Warehouse, Warehouse - Employee, Member - Item (seller and inspector), Category - Item, Warehouse - Item, Item - Auction | FK on the "many" side. Item has two FKs to Member (`SellerId`, `InspectorId`), plus a CHECK that they differ. |
| **M:N** | Member - Auction through **Bid**, and Member - Auction through **AuctionFollow** | A table in the middle. Bid has its own `BidId` because a member can bid many times on one auction. AuctionFollow uses the composite PK (MemberId, AuctionId) because nobody follows twice. |
| **Recursive** | Member invited by Member; Category parent Category | Nullable FK to the same table (`InvitedByMemberId`, `ParentCategoryId`). NULL means "nobody invited him" / "top-level category". |
| **Circular** | Warehouse has Employees, and one Employee manages the Warehouse | `Employee.WarehouseId` (NOT NULL) and `Warehouse.ManagerId` (nullable, with `ManagerSince`). The manager is nullable, otherwise neither row could be inserted first. A filtered unique index keeps "one warehouse per manager". |
| **Weak entity** | ItemPhoto | No key of its own: composite PK (ItemId, Position). The FK to Item is `ON DELETE CASCADE`. |

## 2. Data type choices

- **GUID for Member, BIGINT for Bid.** The mobile app creates the member ID on the phone before the server sees it, so IDs must be globally unique without coordination - an IDENTITY counter would collide. Bids are created by the server in order and there will be billions of them, so a BIGINT IDENTITY (INT stops at 2.1 billion) is smaller and faster to index than a GUID.
- **FLOAT for GPS, DECIMAL for money.** GPS values are approximate measurements with many decimals, so tiny binary rounding does not matter. Money must be exact: FLOAT cannot store 0.10 exactly and errors would accumulate in balances, so DECIMAL(12,2) is used.
- **DATETIMEOFFSET for auctions.** Members live in +02:00, +03:00 and +04:00, and the start and end must keep the offset they were entered with. DATETIME2 would lose it.

## 3. Why the circular relationship cannot be created inside CREATE TABLE

Warehouse needs Employee to exist (FK `ManagerId`) and Employee needs Warehouse to exist (FK `WarehouseId`). Whichever table is created first references a table that does not exist yet, so the statement fails. The columns are created inside CREATE TABLE and the FK constraints are added later with ALTER TABLE (task 3.1), when both tables exist.

## 4. Order I filled the tables in, and why

1. `Membership.City` - no dependencies.
2. `Membership.Member` - needs City. Inviters first, then members they invited (self-FK).
3. `Membership.Wallet` - needs Member.
4. `Logistics.Warehouse` - needs City. `ManagerId` / `ManagerSince` left empty for now.
5. `Logistics.Employee` - needs Member and Warehouse.
6. Back to `Warehouse` - fill `ManagerId` and `ManagerSince` (Employee now exists).
7. `Catalog.Category` - parents first, then children.
8. `Catalog.Item` - needs Member, Category, Warehouse.
9. `Catalog.ItemPhoto` - needs Item.
10. `Bidding.Auction` - needs Item.
11. `Bidding.Bid` and `Marketing.AuctionFollow` - need Auction and Member.

## 5. The errors in 3.6 and 3.11

- **3.6** - `ALTER COLUMN MaxItems SMALLINT NOT NULL` fails with *Msg 5074: The object 'CK_Warehouse_MaxItems' is dependent on column 'MaxItems'* (then Msg 4922). The CHECK `MaxItems > 0` is attached to the column. Fix: drop the CHECK, change the type to SMALLINT (max 32,767, the smallest type that holds 30,000; TINYINT stops at 255), then re-create the CHECK as `MaxItems > 0 AND MaxItems <= 30000`.
- **3.11** - `DROP COLUMN IsVerified` fails with *Msg 5074: The object 'DF_Member_IsVerified' is dependent on column 'IsVerified'*. The named DEFAULT constraint is attached to it. Fix: `DROP CONSTRAINT DF_Member_IsVerified` first, then drop the column. This is why every constraint is named.

## 6. Hand trace of LeetCode 238 for [1, 2, 3, 4]

prefix[i] = product of everything left of i; suffix[i] = product of everything right of i; answer[i] = prefix[i] * suffix[i].

| i | nums[i] | prefix[i] | suffix[i] | answer |
|---|---|---|---|---|
| 0 | 1 | 1 | 24 (2*3*4) | 24 |
| 1 | 2 | 1 (1) | 12 (3*4) | 12 |
| 2 | 3 | 2 (1*2) | 4 | 8 |
| 3 | 4 | 6 (1*2*3) | 1 | 6 |

Result: [24, 12, 8, 6]. The O(1)-space version stores the prefix products in the answer array, then walks from the right with one running suffix variable (1, then 4, 12, 24) and multiplies it in.
