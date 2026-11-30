using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Follow.Infrastructure.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddMusicFolderUploads : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "MusicImportFolderUploads",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    FolderName = table.Column<string>(type: "character varying(128)", maxLength: 128, nullable: false),
                    ExpectedFileCount = table.Column<int>(type: "integer", nullable: false),
                    ExpectedBytes = table.Column<long>(type: "bigint", nullable: false),
                    ExpiresAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    ManifestSealedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CompletedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    ClosedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MusicImportFolderUploads", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MusicImportFolderUploads_MusicImportBatches_Id",
                        column: x => x.Id,
                        principalTable: "MusicImportBatches",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "MusicImportUploadFiles",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    UploadId = table.Column<Guid>(type: "uuid", nullable: false),
                    RelativePath = table.Column<string>(type: "character varying(1024)", maxLength: 1024, nullable: false),
                    Length = table.Column<long>(type: "bigint", nullable: false),
                    LastModifiedMilliseconds = table.Column<long>(type: "bigint", nullable: false),
                    CompletedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CompletionLeaseUntil = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CleanupQueuedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    Version = table.Column<int>(type: "integer", nullable: false),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MusicImportUploadFiles", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MusicImportUploadFiles_MusicImportFolderUploads_UploadId",
                        column: x => x.UploadId,
                        principalTable: "MusicImportFolderUploads",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_MusicImportUploadFiles_MusicImportItems_Id",
                        column: x => x.Id,
                        principalTable: "MusicImportItems",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "MusicImportUploadParts",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    FileId = table.Column<Guid>(type: "uuid", nullable: false),
                    PartNumber = table.Column<int>(type: "integer", nullable: false),
                    Length = table.Column<long>(type: "bigint", nullable: false),
                    Sha256 = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    ObjectPath = table.Column<string>(type: "character varying(1024)", maxLength: 1024, nullable: false),
                    StoredAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MusicImportUploadParts", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MusicImportUploadParts_MusicImportUploadFiles_FileId",
                        column: x => x.FileId,
                        principalTable: "MusicImportUploadFiles",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_MusicImportFolderUploads_ClosedAt_CompletedAt_ExpiresAt",
                table: "MusicImportFolderUploads",
                columns: new[] { "ClosedAt", "CompletedAt", "ExpiresAt" });

            migrationBuilder.CreateIndex(
                name: "IX_MusicImportUploadFiles_UploadId_RelativePath",
                table: "MusicImportUploadFiles",
                columns: new[] { "UploadId", "RelativePath" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_MusicImportUploadParts_FileId_PartNumber",
                table: "MusicImportUploadParts",
                columns: new[] { "FileId", "PartNumber" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "MusicImportUploadParts");

            migrationBuilder.DropTable(
                name: "MusicImportUploadFiles");

            migrationBuilder.DropTable(
                name: "MusicImportFolderUploads");
        }
    }
}
