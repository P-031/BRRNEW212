import { prisma } from "../db/prisma";

export function updateProfile(id: string, data: { phone: string | null | undefined; email: string | null | undefined }) {
  return prisma.user.update({
    where: { id },
    data: { phone: data.phone, email: data.email },
  });
}

export function setPhoto(id: string, photoUrl: string) {
  return prisma.user.update({ where: { id }, data: { photoUrl } });
}

export function listOfficers() {
  return prisma.user.findMany({
    where: { role: "OFFICER" },
    orderBy: { displayName: "asc" },
  });
}

export function listFarmerLinks(officerId: string) {
  return prisma.farmerCare.findMany({
    where: { officerId },
    orderBy: { createdAt: "asc" },
    include: { farmer: true },
  });
}

export function findFarmerById(id: string) {
  return prisma.user.findUnique({ where: { id } });
}

export function findFarmerByUsername(username: string) {
  return prisma.user.findUnique({ where: { username } });
}

export function findLink(officerId: string, farmerId: string) {
  return prisma.farmerCare.findUnique({
    where: { officerId_farmerId: { officerId, farmerId } },
  });
}

export function createLink(officerId: string, farmerId: string) {
  return prisma.farmerCare.create({
    data: { officerId, farmerId },
  });
}

export function deleteLink(officerId: string, farmerId: string) {
  return prisma.farmerCare.deleteMany({
    where: { officerId, farmerId },
  });
}
