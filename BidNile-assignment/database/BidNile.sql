/* =====================================================================
   BidNile Online Auctions  -  SQL Server (2019+)
   Task 2 (CREATE) + Task 3 (ALTER)
   Runs top to bottom with one F5 on a fresh server.

   Schemas (4):  Membership | Logistics | Catalog | Bidding
   (Task 3.12 later adds a 5th schema, Marketing, as the business asks.)

   NOTE ON JSON: the native JSON type exists only in SQL Server 2025 /
   Azure SQL. To run on 2019+, Item.SpecsJson is NVARCHAR(MAX) with
   CHECK (ISJSON(SpecsJson) = 1), which the assignment allows.
   ===================================================================== */

IF DB_ID(N'BidNile') IS NULL
    CREATE DATABASE BidNile;
GO

USE BidNile;
GO

/* ---------------------------------------------------------------------
   SCHEMAS
   --------------------------------------------------------------------- */
CREATE SCHEMA Membership;   -- who the people are: cities, members, wallets
GO
CREATE SCHEMA Logistics;    -- physical side: warehouses and their staff
GO
CREATE SCHEMA Catalog;      -- what is sold: categories, items, photos
GO
CREATE SCHEMA Bidding;      -- how it is sold: auctions, bids, follows
GO

/* =====================================================================
   TASK 2 - CREATE TABLES (all constraints except FKs)
   ===================================================================== */

/* ---------- Membership.City ---------- */
CREATE TABLE Membership.City
(
    CityId       INT IDENTITY(1,1) NOT NULL,              -- PK INT IDENTITY
    Name         NVARCHAR(60)      NOT NULL,              -- Arabic or English
    CountryCode  CHAR(2)           NOT NULL,              -- EG / SA / AE
    CONSTRAINT PK_City PRIMARY KEY (CityId),
    CONSTRAINT CK_City_CountryCode CHECK (CountryCode IN ('EG', 'SA', 'AE')),
    CONSTRAINT UQ_City_CountryCode_Name UNIQUE (CountryCode, Name)   -- composite UNIQUE
);
GO

/* ---------- Membership.Member ---------- */
CREATE TABLE Membership.Member
(
    MemberId           UNIQUEIDENTIFIER NOT NULL
                       CONSTRAINT DF_Member_MemberId DEFAULT NEWID(),   -- app sends one, server fills if missing
    FullName           NVARCHAR(100)    NOT NULL,                       -- as written on the ID (Arabic/English)
    Email              VARCHAR(254)     NOT NULL,
    Mobile             VARCHAR(16)      NOT NULL,                       -- +201001234567
    NationalId         VARCHAR(20)      NOT NULL,                       -- letters + digits
    BirthDate          DATE             NOT NULL,
    IsVerified         BIT              NOT NULL
                       CONSTRAINT DF_Member_IsVerified DEFAULT 0,       -- new accounts are not verified
    RegisteredAt       DATETIME2(3)     NOT NULL
                       CONSTRAINT DF_Member_RegisteredAt DEFAULT SYSUTCDATETIME(),
    CityId             INT              NOT NULL,                       -- FK -> City (1:N)
    InvitedByMemberId  UNIQUEIDENTIFIER NULL,                           -- FK -> Member (recursive 1:N)
    CONSTRAINT PK_Member PRIMARY KEY (MemberId),                        -- PK UNIQUEIDENTIFIER with default
    CONSTRAINT UQ_Member_Email      UNIQUE (Email),
    CONSTRAINT UQ_Member_NationalId UNIQUE (NationalId),
    CONSTRAINT CK_Member_Email      CHECK (Email LIKE '%_@_%._%'),
    CONSTRAINT CK_Member_Mobile     CHECK (Mobile LIKE '+[1-9]%' AND SUBSTRING(Mobile, 2, 15) NOT LIKE '%[^0-9]%'),
    CONSTRAINT CK_Member_NationalId CHECK (NationalId NOT LIKE '%[^A-Za-z0-9]%'),
    CONSTRAINT CK_Member_BirthDate  CHECK (BirthDate <= DATEADD(YEAR, -18, CAST(GETDATE() AS DATE))),   -- 18 or older
    CONSTRAINT CK_Member_NotSelfInvited CHECK (InvitedByMemberId IS NULL OR InvitedByMemberId <> MemberId)
);
GO

/* ---------- Membership.Wallet  (1:1 with Member, shared primary key) ---------- */
CREATE TABLE Membership.Wallet
(
    MemberId     UNIQUEIDENTIFIER NOT NULL,                             -- PK and FK -> Member
    Balance      DECIMAL(12,2)    NOT NULL
                 CONSTRAINT DF_Wallet_Balance DEFAULT 0,
    HeldAmount   DECIMAL(12,2)    NOT NULL
                 CONSTRAINT DF_Wallet_HeldAmount DEFAULT 0,
    Currency     CHAR(3)          NOT NULL
                 CONSTRAINT DF_Wallet_Currency DEFAULT 'EGP',
    UpdatedAt    DATETIME2(3)     NOT NULL
                 CONSTRAINT DF_Wallet_UpdatedAt DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_Wallet PRIMARY KEY (MemberId),
    CONSTRAINT CK_Wallet_Balance    CHECK (Balance >= 0),
    CONSTRAINT CK_Wallet_HeldAmount CHECK (HeldAmount >= 0),
    CONSTRAINT CK_Wallet_Currency   CHECK (Currency NOT LIKE '%[^A-Za-z]%'),
    CONSTRAINT CK_Wallet_Held_Not_Above_Balance CHECK (HeldAmount <= Balance)   -- table-level CHECK
);
GO

/* ---------- Logistics.Warehouse ---------- */
CREATE TABLE Logistics.Warehouse
(
    WarehouseId     INT IDENTITY(1,1) NOT NULL,
    Name            NVARCHAR(80)      NOT NULL,
    Capacity        INT               NOT NULL,                         -- renamed to MaxItems in 3.4
    CityId          INT               NOT NULL,                         -- FK -> City
    Latitude        FLOAT             NOT NULL,                         -- approximate measurement
    Longitude       FLOAT             NOT NULL,
    ManagerId       UNIQUEIDENTIFIER  NULL,                             -- FK -> Employee (circular, added in 3.1)
    ManagerSince    DATE              NULL,
    CONSTRAINT PK_Warehouse PRIMARY KEY (WarehouseId),
    CONSTRAINT UQ_Warehouse_Name UNIQUE (Name),
    CONSTRAINT CK_Warehouse_Capacity  CHECK (Capacity > 0),
    CONSTRAINT CK_Warehouse_Latitude  CHECK (Latitude  BETWEEN -90  AND 90),
    CONSTRAINT CK_Warehouse_Longitude CHECK (Longitude BETWEEN -180 AND 180),
    -- manager and start date travel together: both filled or both empty
    CONSTRAINT CK_Warehouse_Manager_Pair CHECK ((ManagerId IS NULL AND ManagerSince IS NULL)
                                             OR (ManagerId IS NOT NULL AND ManagerSince IS NOT NULL))
);
GO

-- "A person manages one warehouse at most". A plain UNIQUE constraint would allow only ONE
-- warehouse without a manager (SQL Server treats NULLs as equal), so this is a filtered unique index.
CREATE UNIQUE NONCLUSTERED INDEX UQ_Warehouse_ManagerId
    ON Logistics.Warehouse (ManagerId)
    WHERE ManagerId IS NOT NULL;
GO

/* ---------- Logistics.Employee  (a member who is also staff: 1:1 subtype, shared PK) ---------- */
CREATE TABLE Logistics.Employee
(
    MemberId     UNIQUEIDENTIFIER NOT NULL,                             -- PK and FK -> Member
    WarehouseId  INT              NOT NULL,                             -- FK -> Warehouse (1:N)
    CONSTRAINT PK_Employee PRIMARY KEY (MemberId)
);
GO

/* ---------- Catalog.Category  (tree, code given by merchandising) ---------- */
CREATE TABLE Catalog.Category
(
    CategoryId        INT          NOT NULL,                            -- PK INT without identity (100, 110, 200 ...)
    ParentCategoryId  INT          NULL,                                -- FK -> Category (recursive), NULL = top level
    NameEn            VARCHAR(50)  NOT NULL,
    NameAr            NVARCHAR(50) NULL,
    CommissionPct     DECIMAL(4,2) NOT NULL,                            -- 7.50 = 7.5 %
    CONSTRAINT PK_Category PRIMARY KEY (CategoryId),
    CONSTRAINT UQ_Category_NameEn UNIQUE (NameEn),
    CONSTRAINT CK_Category_CommissionPct CHECK (CommissionPct BETWEEN 0 AND 30),
    CONSTRAINT CK_Category_NotOwnParent  CHECK (ParentCategoryId IS NULL OR ParentCategoryId <> CategoryId)
);
GO

/* ---------- Catalog.Item ---------- */
CREATE TABLE Catalog.Item
(
    ItemId          INT IDENTITY(1,1) NOT NULL,
    Title           NVARCHAR(150)     NOT NULL,
    Description     NVARCHAR(MAX)     NULL,                             -- optional, no fixed length
    ConditionScore  TINYINT           NOT NULL,                         -- 1 broken ... 10 brand new
    SpecsJson       NVARCHAR(MAX)     NOT NULL                          -- JSON document (see note at top)
                    CONSTRAINT DF_Item_SpecsJson DEFAULT N'{}',
    SellerId        UNIQUEIDENTIFIER  NOT NULL,                         -- FK -> Member
    InspectorId     UNIQUEIDENTIFIER  NULL,                             -- FK -> Member (set after inspection)
    CategoryId      INT               NOT NULL,                         -- FK -> Category
    WarehouseId     INT               NULL,                             -- FK -> Warehouse (NULL until it arrives)
    ListedAt        DATETIME2(3)      NOT NULL
                    CONSTRAINT DF_Item_ListedAt DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_Item PRIMARY KEY (ItemId),
    CONSTRAINT CK_Item_ConditionScore CHECK (ConditionScore BETWEEN 1 AND 10),
    CONSTRAINT CK_Item_SpecsJson      CHECK (ISJSON(SpecsJson) = 1),
    CONSTRAINT CK_Item_Inspector_Not_Seller CHECK (InspectorId IS NULL OR InspectorId <> SellerId)
);
GO

/* ---------- Catalog.ItemPhoto  (weak entity, composite PK) ---------- */
CREATE TABLE Catalog.ItemPhoto
(
    ItemId    INT          NOT NULL,                                    -- FK -> Item (part of PK)
    Position  TINYINT      NOT NULL,                                    -- 1st ... 20th (part of PK)
    Url       VARCHAR(500) NOT NULL,
    IsMain    BIT          NOT NULL
              CONSTRAINT DF_ItemPhoto_IsMain DEFAULT 0,
    CONSTRAINT PK_ItemPhoto PRIMARY KEY (ItemId, Position),             -- composite PK
    CONSTRAINT CK_ItemPhoto_Position CHECK (Position BETWEEN 1 AND 20),
    CONSTRAINT CK_ItemPhoto_Url      CHECK (Url LIKE 'http%')
);
GO

/* ---------- Bidding.Auction ---------- */
CREATE TABLE Bidding.Auction
(
    AuctionId      INT IDENTITY(1,1) NOT NULL,
    ItemId         INT               NOT NULL,                          -- FK -> Item (an item can have many auctions)
    StartingPrice  DECIMAL(12,2)     NOT NULL,
    ReservePrice   DECIMAL(12,2)     NULL,                              -- hidden, optional
    BidIncrement   DECIMAL(12,2)     NOT NULL
                   CONSTRAINT DF_Auction_BidIncrement DEFAULT 50.00,
    StartsAt       DATETIMEOFFSET(0) NOT NULL,                          -- keeps the offset (+02:00 / +03:00 / +04:00)
    EndsAt         DATETIMEOFFSET(0) NOT NULL,
    Status         VARCHAR(15)       NOT NULL
                   CONSTRAINT DF_Auction_Status DEFAULT 'Draft',
    CONSTRAINT PK_Auction PRIMARY KEY (AuctionId),
    CONSTRAINT CK_Auction_StartingPrice CHECK (StartingPrice > 0),
    CONSTRAINT CK_Auction_BidIncrement  CHECK (BidIncrement > 0),
    CONSTRAINT CK_Auction_Status        CHECK (Status IN ('Draft', 'Live', 'Ended', 'Cancelled')),
    CONSTRAINT CK_Auction_Reserve_Min   CHECK (ReservePrice IS NULL OR ReservePrice >= StartingPrice),
    CONSTRAINT CK_Auction_EndsAfterStart CHECK (EndsAt > StartsAt)
);
GO

/* ---------- Bidding.Bid  (M:N Member <-> Auction, with its own key) ---------- */
CREATE TABLE Bidding.Bid
(
    BidId      BIGINT IDENTITY(1,1) NOT NULL,                           -- PK BIGINT IDENTITY (> 2.1 billion rows)
    AuctionId  INT                  NOT NULL,                           -- FK -> Auction
    BidderId   UNIQUEIDENTIFIER     NOT NULL,                           -- FK -> Member
    Amount     DECIMAL(12,2)        NOT NULL,
    PlacedAt   DATETIME2(3)         NOT NULL
               CONSTRAINT DF_Bid_PlacedAt DEFAULT SYSUTCDATETIME(),
    IpAddress  VARCHAR(45)          NOT NULL,                           -- IPv4 or IPv6; renamed DeviceIp in 3.4
    CONSTRAINT PK_Bid PRIMARY KEY (BidId),
    CONSTRAINT UQ_Bid_Auction_Amount UNIQUE (AuctionId, Amount),        -- same amount twice in one auction is not allowed
    CONSTRAINT CK_Bid_Amount CHECK (Amount > 0)
);
GO

/* ---------- Bidding.AuctionFollow  (M:N Member <-> Auction, composite PK) ---------- */
CREATE TABLE Bidding.AuctionFollow
(
    MemberId    UNIQUEIDENTIFIER NOT NULL,                              -- FK -> Member
    AuctionId   INT              NOT NULL,                              -- FK -> Auction
    FollowedAt  DATETIME2(3)     NOT NULL
                CONSTRAINT DF_AuctionFollow_FollowedAt DEFAULT SYSUTCDATETIME(),
    CONSTRAINT PK_AuctionFollow PRIMARY KEY (MemberId, AuctionId)       -- nobody follows the same auction twice
);
GO

/* =====================================================================
   TASK 3 - ALTER: the business changes (tables already hold data)
   ===================================================================== */

-- 3.1 Connect everything: every FK. Only Item -> ItemPhoto cascades; all others NO ACTION.
-- (This is also where the circular Warehouse <-> Employee link is finally created:
--  each table needs the other to exist first, so neither FK could live inside CREATE TABLE.)
ALTER TABLE Membership.Member ADD CONSTRAINT FK_Member_City
    FOREIGN KEY (CityId) REFERENCES Membership.City (CityId) ON DELETE NO ACTION;
ALTER TABLE Membership.Member ADD CONSTRAINT FK_Member_Inviter
    FOREIGN KEY (InvitedByMemberId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Membership.Wallet ADD CONSTRAINT FK_Wallet_Member
    FOREIGN KEY (MemberId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Logistics.Warehouse ADD CONSTRAINT FK_Warehouse_City
    FOREIGN KEY (CityId) REFERENCES Membership.City (CityId) ON DELETE NO ACTION;
ALTER TABLE Logistics.Warehouse ADD CONSTRAINT FK_Warehouse_Manager
    FOREIGN KEY (ManagerId) REFERENCES Logistics.Employee (MemberId) ON DELETE NO ACTION;
ALTER TABLE Logistics.Employee ADD CONSTRAINT FK_Employee_Member
    FOREIGN KEY (MemberId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Logistics.Employee ADD CONSTRAINT FK_Employee_Warehouse
    FOREIGN KEY (WarehouseId) REFERENCES Logistics.Warehouse (WarehouseId) ON DELETE NO ACTION;
ALTER TABLE Catalog.Category ADD CONSTRAINT FK_Category_Parent
    FOREIGN KEY (ParentCategoryId) REFERENCES Catalog.Category (CategoryId) ON DELETE NO ACTION;
ALTER TABLE Catalog.Item ADD CONSTRAINT FK_Item_Seller
    FOREIGN KEY (SellerId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Catalog.Item ADD CONSTRAINT FK_Item_Inspector
    FOREIGN KEY (InspectorId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Catalog.Item ADD CONSTRAINT FK_Item_Category
    FOREIGN KEY (CategoryId) REFERENCES Catalog.Category (CategoryId) ON DELETE NO ACTION;
ALTER TABLE Catalog.Item ADD CONSTRAINT FK_Item_Warehouse
    FOREIGN KEY (WarehouseId) REFERENCES Logistics.Warehouse (WarehouseId) ON DELETE NO ACTION;
ALTER TABLE Catalog.ItemPhoto ADD CONSTRAINT FK_ItemPhoto_Item
    FOREIGN KEY (ItemId) REFERENCES Catalog.Item (ItemId) ON DELETE CASCADE;
ALTER TABLE Bidding.Auction ADD CONSTRAINT FK_Auction_Item
    FOREIGN KEY (ItemId) REFERENCES Catalog.Item (ItemId) ON DELETE NO ACTION;
ALTER TABLE Bidding.Bid ADD CONSTRAINT FK_Bid_Auction
    FOREIGN KEY (AuctionId) REFERENCES Bidding.Auction (AuctionId) ON DELETE NO ACTION;
ALTER TABLE Bidding.Bid ADD CONSTRAINT FK_Bid_Member
    FOREIGN KEY (BidderId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Bidding.AuctionFollow ADD CONSTRAINT FK_AuctionFollow_Member
    FOREIGN KEY (MemberId) REFERENCES Membership.Member (MemberId) ON DELETE NO ACTION;
ALTER TABLE Bidding.AuctionFollow ADD CONSTRAINT FK_AuctionFollow_Auction
    FOREIGN KEY (AuctionId) REFERENCES Bidding.Auction (AuctionId) ON DELETE NO ACTION;
GO

-- 3.2 App language (ar / en). NOT NULL + default 'ar' fills existing rows. One statement.
ALTER TABLE Membership.Member
    ADD AppLanguage CHAR(2) NOT NULL
        CONSTRAINT DF_Member_AppLanguage DEFAULT 'ar'
        CONSTRAINT CK_Member_AppLanguage CHECK (AppLanguage IN ('ar', 'en'));
GO

-- 3.3 Featured items: NOT NULL Yes/No, default No (existing rows become 0).
ALTER TABLE Catalog.Item
    ADD IsFeatured BIT NOT NULL
        CONSTRAINT DF_Item_IsFeatured DEFAULT 0;
GO

-- 3.4 Renames. Not ALTER TABLE: SQL Server renames columns with the stored procedure sp_rename.
EXEC sp_rename 'Bidding.Bid.IpAddress', 'DeviceIp', 'COLUMN';
GO
EXEC sp_rename 'Logistics.Warehouse.Capacity', 'MaxItems', 'COLUMN';
GO
-- keep the CHECK name in line with the new column name (its definition follows the column automatically)
EXEC sp_rename 'Logistics.CK_Warehouse_Capacity', 'CK_Warehouse_MaxItems', 'OBJECT';
GO

-- 3.5 Full name up to 150 characters. NOT NULL must be repeated, otherwise the column becomes NULLable.
ALTER TABLE Membership.Member ALTER COLUMN FullName NVARCHAR(150) NOT NULL;
GO

-- 3.6 MaxItems <= 30,000 -> smallest type that fits is SMALLINT (max 32,767; TINYINT only reaches 255).
-- The direct attempt FAILS:
--     ALTER TABLE Logistics.Warehouse ALTER COLUMN MaxItems SMALLINT NOT NULL;
--     Msg 5074: The object 'CK_Warehouse_MaxItems' is dependent on column 'MaxItems'.
--     Msg 4922: ALTER TABLE ALTER COLUMN MaxItems failed because one or more objects access this column.
-- Cause: the CHECK (MaxItems > 0) is attached to the column. Fix: drop it, change the type, re-create it
-- (keeping "> 0" and adding the new 30,000 ceiling).
-- Existing rows must already be <= 32,767 for the conversion to succeed.
ALTER TABLE Logistics.Warehouse DROP CONSTRAINT CK_Warehouse_MaxItems;
GO
ALTER TABLE Logistics.Warehouse ALTER COLUMN MaxItems SMALLINT NOT NULL;
GO
ALTER TABLE Logistics.Warehouse ADD CONSTRAINT CK_Warehouse_MaxItems CHECK (MaxItems > 0 AND MaxItems <= 30000);
GO

-- 3.7 Max commission is now 25 %: replace the CHECK.
-- Rows above 25 would block the new constraint, so they are capped first.
UPDATE Catalog.Category SET CommissionPct = 25 WHERE CommissionPct > 25;
GO
ALTER TABLE Catalog.Category DROP CONSTRAINT CK_Category_CommissionPct;
GO
ALTER TABLE Catalog.Category ADD CONSTRAINT CK_Category_CommissionPct CHECK (CommissionPct BETWEEN 0 AND 25);
GO

-- 3.8 New status PendingReview, and it becomes the default. Both the CHECK and the DEFAULT are replaced.
ALTER TABLE Bidding.Auction DROP CONSTRAINT CK_Auction_Status;
GO
ALTER TABLE Bidding.Auction DROP CONSTRAINT DF_Auction_Status;
GO
ALTER TABLE Bidding.Auction ADD CONSTRAINT CK_Auction_Status
    CHECK (Status IN ('PendingReview', 'Draft', 'Live', 'Ended', 'Cancelled'));
ALTER TABLE Bidding.Auction ADD CONSTRAINT DF_Auction_Status DEFAULT 'PendingReview' FOR Status;
GO

-- 3.9 Optional Buy Now price (NULL = not offered) + CHECK that it is above the starting price.
ALTER TABLE Bidding.Auction ADD BuyNowPrice DECIMAL(12,2) NULL;
GO
-- WITH CHECK: validate existing rows. The column was just added, so every old row is NULL and passes,
-- which means the validation is free and the constraint stays "trusted" (the optimizer can rely on it).
-- WITH NOCHECK would skip validation, leave the constraint untrusted, and give no benefit here.
ALTER TABLE Bidding.Auction WITH CHECK ADD CONSTRAINT CK_Auction_BuyNowPrice
    CHECK (BuyNowPrice IS NULL OR BuyNowPrice > StartingPrice);
GO

-- 3.10 Mobile must be unique. (Existing duplicate mobiles must be cleaned first or this fails.)
ALTER TABLE Membership.Member ADD CONSTRAINT UQ_Member_Mobile UNIQUE (Mobile);
GO

-- 3.11 VerifiedAt replaces IsVerified.
ALTER TABLE Membership.Member ADD VerifiedAt DATETIME2(3) NULL;
GO
-- carry over the old Yes/No: already-verified members get a timestamp (the real moment is unknown)
UPDATE Membership.Member SET VerifiedAt = SYSUTCDATETIME() WHERE IsVerified = 1;
GO
-- The direct drop FAILS:
--     ALTER TABLE Membership.Member DROP COLUMN IsVerified;
--     Msg 5074: The object 'DF_Member_IsVerified' is dependent on column 'IsVerified'.
--     Msg 4922: ALTER TABLE DROP COLUMN IsVerified failed because one or more objects access this column.
-- Cause: the named DEFAULT constraint is attached to the column. Fix: drop the default first.
ALTER TABLE Membership.Member DROP CONSTRAINT DF_Member_IsVerified;
GO
ALTER TABLE Membership.Member DROP COLUMN IsVerified;
GO

-- 3.12 Marketing owns engagement data: new schema + move the "followed auctions" table into it.
CREATE SCHEMA Marketing;
GO
ALTER SCHEMA Marketing TRANSFER Bidding.AuctionFollow;
GO
