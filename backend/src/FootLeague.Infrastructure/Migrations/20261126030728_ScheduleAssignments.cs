using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class ScheduleAssignments : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddUniqueConstraint(
                name: "AK_fixtures_id_competition_id",
                table: "fixtures",
                columns: new[] { "id", "competition_id" });

            migrationBuilder.CreateTable(
                name: "schedule_assignments",
                columns: table => new
                {
                    fixture_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    venue_name = table.Column<string>(type: "character varying(150)", maxLength: 150, nullable: false),
                    venue_key = table.Column<string>(type: "character varying(150)", maxLength: 150, nullable: false),
                    starts_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_schedule_assignments", x => x.fixture_id);
                    table.ForeignKey(
                        name: "FK_schedule_assignments_fixtures_fixture_id_competition_id",
                        columns: x => new { x.fixture_id, x.competition_id },
                        principalTable: "fixtures",
                        principalColumns: new[] { "id", "competition_id" },
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_schedule_assignments_competition_id_starts_at_venue_key",
                table: "schedule_assignments",
                columns: new[] { "competition_id", "starts_at", "venue_key" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_schedule_assignments_fixture_id_competition_id",
                table: "schedule_assignments",
                columns: new[] { "fixture_id", "competition_id" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "schedule_assignments");

            migrationBuilder.DropUniqueConstraint(
                name: "AK_fixtures_id_competition_id",
                table: "fixtures");
        }
    }
}
