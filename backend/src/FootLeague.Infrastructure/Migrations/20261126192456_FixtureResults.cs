using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class FixtureResults : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "fixture_results",
                columns: table => new
                {
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    home_score = table.Column<int>(type: "integer", nullable: false),
                    away_score = table.Column<int>(type: "integer", nullable: false),
                    updated_by = table.Column<Guid>(type: "uuid", nullable: false),
                    updated_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_fixture_results", x => x.fixture_id);
                    table.CheckConstraint("nonnegative_fixture_scores", "home_score >= 0 AND away_score >= 0");
                    table.ForeignKey(
                        name: "FK_fixture_results_fixtures_fixture_id_competition_id",
                        columns: x => new { x.fixture_id, x.competition_id },
                        principalTable: "fixtures",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_fixture_results_users_updated_by",
                        column: x => x.updated_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateIndex(
                name: "IX_fixture_results_fixture_id_competition_id",
                table: "fixture_results",
                columns: new[] { "fixture_id", "competition_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_fixture_results_updated_by",
                table: "fixture_results",
                column: "updated_by");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "fixture_results");
        }
    }
}
