
-- Clients Table
CREATE TABLE Clients (
    ClientId INT IDENTITY(1,1) PRIMARY KEY,
    ClientCode NVARCHAR(30) UNIQUE NOT NULL,
    FirstName NVARCHAR(50),
    LastName NVARCHAR(50),
    CreatedAt DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Client Details Table
CREATE TABLE ClientDetails (
    ClientDetailId INT IDENTITY(1,1) PRIMARY KEY,
    ClientId INT UNIQUE NOT NULL,
    PersonalNumber NVARCHAR(11) UNIQUE,
    BirthDate DATE,
    Phone NVARCHAR(20),
    Email NVARCHAR(100),
    FOREIGN KEY (ClientId) REFERENCES Clients(ClientId)
);
GO

-- Accounts Table
CREATE TABLE Accounts (
    AccountId INT IDENTITY(1,1) PRIMARY KEY,
    ClientId INT NOT NULL,
    AccountNumber NVARCHAR(20) UNIQUE NOT NULL,
    Balance DECIMAL(18,2) NOT NULL DEFAULT 0,
    IsActive BIT DEFAULT 1,
    CreatedAt DATETIME2 DEFAULT SYSDATETIME(),
    FOREIGN KEY (ClientId) REFERENCES Clients(ClientId)
);
GO

-- Transactions Table
CREATE TABLE Transactions (
    TransactionId BIGINT IDENTITY(1,1) PRIMARY KEY,
    AccountId INT NOT NULL,
    TransactionType NVARCHAR(20), -- DEPOSIT, WITHDRAW, TRANSFER_IN, TRANSFER_OUT
    Amount DECIMAL(18,2) NOT NULL,
    RelatedAccountId INT NULL,
    CreatedAt DATETIME2 DEFAULT SYSDATETIME(),
    FOREIGN KEY (AccountId) REFERENCES Accounts(AccountId)
);
GO

/* =============================================
   2. USER DEFINED FUNCTIONS
   ============================================= */

CREATE FUNCTION fn_CheckSufficientBalance
(
    @AccountId INT,
    @Amount DECIMAL(18,2)
)
RETURNS BIT
AS
BEGIN
    DECLARE @Result BIT = 0;

    IF EXISTS (
        SELECT 1 
        FROM Accounts 
        WHERE AccountId = @AccountId 
          AND Balance >= @Amount 
          AND IsActive = 1
    )
    BEGIN
        SET @Result = 1;
    END

    RETURN @Result;
END
GO

/* =============================================
   3. STORED PROCEDURES
   ============================================= */

-- 3.1 Register Client
CREATE PROCEDURE sp_RegisterClient
    @ClientCode NVARCHAR(30),
    @FirstName NVARCHAR(50),
    @LastName NVARCHAR(50),
    @PersonalNumber NVARCHAR(11),
    @BirthDate DATE,
    @Phone NVARCHAR(20),
    @Email NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Validation: Duplicate Personal Number
        IF EXISTS (SELECT 1 FROM ClientDetails WHERE PersonalNumber = @PersonalNumber)
            THROW 50001, 'Client with this Personal Number already exists.', 1;

        -- Insert into Clients
        DECLARE @NewClientId INT;
        INSERT INTO Clients (ClientCode, FirstName, LastName)
        VALUES (@ClientCode, @FirstName, @LastName);

        SET @NewClientId = SCOPE_IDENTITY();

        -- Insert into ClientDetails
        INSERT INTO ClientDetails (ClientId, PersonalNumber, BirthDate, Phone, Email)
        VALUES (@NewClientId, @PersonalNumber, @BirthDate, @Phone, @Email);

        COMMIT TRANSACTION;
        PRINT 'Client registered successfully.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END
GO

-- 3.2 Open Account
CREATE PROCEDURE sp_OpenAccount
    @ClientId INT
AS
BEGIN
    SET NOCOUNT ON;
    
    -- Validation: Client exists
    IF NOT EXISTS (SELECT 1 FROM Clients WHERE ClientId = @ClientId)
        THROW 50002, 'Client not found.', 1;

    -- Generate Unique Account Number (Mock logic: GE + Random Numbers)
    DECLARE @NewAccNumber NVARCHAR(20);
    SET @NewAccNumber = 'GE' + RIGHT('000000000' + CAST(ABS(CHECKSUM(NEWID())) AS VARCHAR(20)), 12);

    INSERT INTO Accounts (ClientId, AccountNumber, Balance, IsActive)
    VALUES (@ClientId, @NewAccNumber, 0, 1);

    PRINT 'Account created: ' + @NewAccNumber;
END
GO

-- 3.3 Deposit Funds
CREATE PROCEDURE sp_Deposit
    @AccountId INT,
    @Amount DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        -- Validation
        IF @Amount <= 0 THROW 50003, 'Amount must be greater than zero.', 1;
        
        -- Check if account exists and is active
        IF NOT EXISTS (SELECT 1 FROM Accounts WHERE AccountId = @AccountId AND IsActive = 1)
             THROW 50004, 'Account not found or inactive.', 1;

        BEGIN TRANSACTION;
            
            -- Update Balance
            UPDATE Accounts 
            SET Balance = Balance + @Amount 
            WHERE AccountId = @AccountId;

            -- Log Transaction
            INSERT INTO Transactions (AccountId, TransactionType, Amount)
            VALUES (@AccountId, 'DEPOSIT', @Amount);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END
GO

-- 3.4 Withdraw Funds
CREATE PROCEDURE sp_Withdraw
    @AccountId INT,
    @Amount DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        -- Validation
        IF @Amount <= 0 THROW 50003, 'Amount must be greater than zero.', 1;

        -- Check Balance using Function
        IF dbo.fn_CheckSufficientBalance(@AccountId, @Amount) = 0
            THROW 50005, 'Insufficient funds or inactive account.', 1;

        BEGIN TRANSACTION;

            -- Deduct Balance
            UPDATE Accounts 
            SET Balance = Balance - @Amount 
            WHERE AccountId = @AccountId;

            -- Log Transaction
            INSERT INTO Transactions (AccountId, TransactionType, Amount)
            VALUES (@AccountId, 'WITHDRAW', @Amount);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END
GO

-- 3.5 Transfer Funds
CREATE PROCEDURE sp_Transfer
    @FromAccountId INT,
    @ToAccountId INT,
    @Amount DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        -- Validations
        IF @Amount <= 0 THROW 50003, 'Amount must be greater than zero.', 1;
        IF @FromAccountId = @ToAccountId THROW 50006, 'Cannot transfer to the same account.', 1;
        
        -- Check Sender Balance
        IF dbo.fn_CheckSufficientBalance(@FromAccountId, @Amount) = 0
            THROW 50005, 'Sender has insufficient funds.', 1;

        -- Check Receiver Existence
        IF NOT EXISTS (SELECT 1 FROM Accounts WHERE AccountId = @ToAccountId AND IsActive = 1)
            THROW 50007, 'Receiver account not found or inactive.', 1;

        BEGIN TRANSACTION;

            -- 1. Deduct from Sender
            UPDATE Accounts 
            SET Balance = Balance - @Amount 
            WHERE AccountId = @FromAccountId;

            -- 2. Add to Receiver
            UPDATE Accounts 
            SET Balance = Balance + @Amount 
            WHERE AccountId = @ToAccountId;

            -- 3. Log Sender Transaction
            INSERT INTO Transactions (AccountId, TransactionType, Amount, RelatedAccountId)
            VALUES (@FromAccountId, 'TRANSFER_OUT', @Amount, @ToAccountId);

            -- 4. Log Receiver Transaction
            INSERT INTO Transactions (AccountId, TransactionType, Amount, RelatedAccountId)
            VALUES (@ToAccountId, 'TRANSFER_IN', @Amount, @FromAccountId);

        COMMIT TRANSACTION;
        PRINT 'Transfer completed successfully.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END
GO

/* =============================================
   4. TESTING SCRIPT (DEMO)
   ============================================= */
PRINT '--- STARTING DEMO ---';

-- 1. Register Clients
EXEC sp_RegisterClient 'CL001', 'John', 'Doe', '01010101010', '1990-01-01', '555-0101', 'john@example.com';
EXEC sp_RegisterClient 'CL002', 'Jane', 'Smith', '02020202020', '1992-05-15', '555-0202', 'jane@example.com';

-- 2. Open Accounts
-- Assuming IDs are 1 and 2
EXEC sp_OpenAccount @ClientId = 1;
EXEC sp_OpenAccount @ClientId = 2;

-- 3. Deposit Money to John (Account 1)
EXEC sp_Deposit @AccountId = 1, @Amount = 1000.00;

-- 4. Withdraw Money from John
EXEC sp_Withdraw @AccountId = 1, @Amount = 200.00;

-- 5. Transfer from John (1) to Jane (2)
EXEC sp_Transfer @FromAccountId = 1, @ToAccountId = 2, @Amount = 300.00;

-- 6. Check Final Results
SELECT 'ACCOUNTS' AS Info, * FROM Accounts;
SELECT 'TRANSACTIONS' AS Info, * FROM Transactions ORDER BY TransactionId DESC;

PRINT '--- DEMO FINISHED ---';
GO