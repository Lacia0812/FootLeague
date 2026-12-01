using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace FootLeague.Infrastructure.Migrations
{
    /// <inheritdoc />
    public partial class InitialLeagues : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "users",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    email = table.Column<string>(type: "character varying(254)", maxLength: 254, nullable: false),
                    display_name = table.Column<string>(type: "text", nullable: false),
                    password_hash = table.Column<string>(type: "text", nullable: false),
                    status = table.Column<string>(type: "text", nullable: false),
                    can_create_competitions = table.Column<bool>(type: "boolean", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_users", x => x.id);
                });

            migrationBuilder.CreateTable(
                name: "competitions",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    name = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    format_code = table.Column<string>(type: "text", nullable: false),
                    status = table.Column<string>(type: "text", nullable: false),
                    timezone = table.Column<string>(type: "text", nullable: false),
                    starts_on = table.Column<DateOnly>(type: "date", nullable: false),
                    ends_on = table.Column<DateOnly>(type: "date", nullable: false),
                    created_by = table.Column<Guid>(type: "uuid", nullable: false),
                    version = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_competitions", x => x.id);
                    table.CheckConstraint("valid_dates", "ends_on >= starts_on");
                    table.ForeignKey(
                        name: "FK_competitions_users_created_by",
                        column: x => x.created_by,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Restrict);
                });

            migrationBuilder.CreateTable(
                name: "competition_rules",
                columns: table => new
                {
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    points_for_win = table.Column<short>(type: "smallint", nullable: false),
                    points_for_draw = table.Column<short>(type: "smallint", nullable: false),
                    points_for_loss = table.Column<short>(type: "smallint", nullable: false),
                    min_players_per_team = table.Column<short>(type: "smallint", nullable: false),
                    max_players_per_team = table.Column<short>(type: "smallint", nullable: false),
                    match_duration_minutes = table.Column<short>(type: "smallint", nullable: false),
                    slot_buffer_minutes = table.Column<short>(type: "smallint", nullable: false),
                    minimum_rest_minutes = table.Column<int>(type: "integer", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_competition_rules", x => x.competition_id);
                    table.CheckConstraint("valid_minutes", "match_duration_minutes > 0 AND slot_buffer_minutes >= 0 AND minimum_rest_minutes >= 0");
                    table.ForeignKey(
                        name: "FK_competition_rules_competitions_competition_id",
                        column: x => x.competition_id,
                        principalTable: "competitions",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "competition_tiebreakers",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    priority = table.Column<short>(type: "smallint", nullable: false),
                    criterion_code = table.Column<string>(type: "text", nullable: false),
                    direction = table.Column<string>(type: "text", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_competition_tiebreakers", x => x.id);
                    table.ForeignKey(
                        name: "FK_competition_tiebreakers_competitions_competition_id",
                        column: x => x.competition_id,
                        principalTable: "competitions",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "role_assignments",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    competition_id = table.Column<Guid>(type: "uuid", nullable: false),
                    role_code = table.Column<string>(type: "text", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_role_assignments", x => x.id);
                    table.ForeignKey(
                        name: "FK_role_assignments_competitions_competition_id",
                        column: x => x.competition_id,
                        principalTable: "competitions",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_role_assignments_users_user_id",
                        column: x => x.user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "IX_competition_tiebreakers_competition_id_criterion_code",
                table: "competition_tiebreakers",
                columns: new[] { "competition_id", "criterion_code" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_competition_tiebreakers_competition_id_priority",
                table: "competition_tiebreakers",
                columns: new[] { "competition_id", "priority" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_competitions_created_by",
                table: "competitions",
                column: "created_by");

            migrationBuilder.CreateIndex(
                name: "IX_role_assignments_competition_id",
                table: "role_assignments",
                column: "competition_id");

            migrationBuilder.CreateIndex(
                name: "IX_role_assignments_user_id_competition_id_role_code",
                table: "role_assignments",
                columns: new[] { "user_id", "competition_id", "role_code" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_users_email",
                table: "users",
                column: "email",
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "competition_rules");

            migrationBuilder.DropTable(
                name: "competition_tiebreakers");

            migrationBuilder.DropTable(
                name: "role_assignments");

            migrationBuilder.DropTable(
                name: "competitions");

            migrationBuilder.DropTable(
                name: "users");
        }
    }
}
